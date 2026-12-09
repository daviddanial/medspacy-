/**
 * Fix 13 — a booking goes to EVERY driver; the first one who accepts it takes it.
 *
 * v1.12 bug (field test): APT-000019 and APT-000020 were booked and confirmed on the calendar, but
 * the drivers' "My jobs" was empty. A booking (appointment) only reached a driver after somebody
 * converted it to a job AND assigned that driver — and the app had no button for either.
 *
 * Now:
 *  - every open booking (not cancelled, not past, no driver yet) is listed for ALL drivers
 *    (`GET /driver/offers`), from the moment it is booked;
 *  - a driver taps Accept → the booking is his (race-safe: serializable transaction + conditional
 *    update; the second driver gets "Another driver already accepted it");
 *      · confirmed booking → it becomes a job with him as the driver at once (→ "My jobs");
 *      · not confirmed yet → it is reserved for him and becomes his job when the office confirms;
 *  - a driver cannot accept two bookings at the same time ("You already have JOB-… then");
 *  - Give back (before the job is started) → it is open for all drivers again;
 *  - a job without a driver (e.g. converted by the office, or given back) is offered the same way.
 * Prices and customer phone numbers are NOT shown before accepting.
 *
 * Fix 14 (owner's rule): a driver accepts a booking ON ITS DAY only, and only once it is CONFIRMED.
 *  - the list holds today's (Addis date) confirmed bookings / driverless jobs only;
 *  - Accept on another day → 409 NOT_TODAY; on a booking that is not confirmed → 409 NOT_CONFIRMED.
 *  A booking the office moves to another day loses its driver and is offered again on the new day.
 */
import type { Request } from 'express';
import { Router } from 'express';
import { z } from 'zod';
import { prisma, financialTx, type Tx } from '../../lib/prisma.js';
import { validate } from '../../middleware/validate.js';
import { audit } from '../../lib/audit.js';
import { Conflict, Forbidden, NotFound } from '../../lib/errors.js';
import { addisDayRange, addisToday, dualDate } from '../../lib/business-time.js';
import { ACTIVE_APPOINTMENT } from '../availability/day-appointments.js';
import { assignCrewTx, convertAppointmentTx } from '../jobs/jobs.service.js';

export const OPEN_JOB = ['BOOKED', 'CONFIRMED', 'ASSIGNED'] as const; // not started yet

/** Fix 14: the clock the offers use — tests set it to the booking's day. */
export const offerClock = { now: () => new Date() };
/** [start, end) of today in Addis Ababa. */
export const offerDay = (now = offerClock.now()) => addisDayRange(addisToday(now));
const onDay = (start: Date, day: { start: Date; end: Date }) => start >= day.start && start < day.end;
const LIVE_ASSIGNMENT = { notIn: ['DECLINED', 'REMOVED'] as ('DECLINED' | 'REMOVED')[] };

/** Only drivers take bookings (they drive the truck). */
function driverOf(req: Request): string {
  const u = req.user!;
  if (u.role !== 'DRIVER' || !u.employeeId) throw Forbidden('Only drivers can take bookings');
  return u.employeeId;
}

/** "You already have JOB-000021 at that time" — the driver's own work that overlaps [start, end). */
export async function driverClash(db: Tx | typeof prisma, employeeId: string, start: Date, end: Date, except: { appointmentId?: string; jobId?: string } = {}): Promise<string | null> {
  const job = await db.jobAssignment.findFirst({
    where: {
      employeeId, status: LIVE_ASSIGNMENT, windowStart: { lt: end }, windowEnd: { gt: start },
      job: { status: { notIn: ['COMPLETED', 'CANCELLED'] }, deletedAt: null, ...(except.jobId && { id: { not: except.jobId } }) },
    },
    include: { job: { select: { number: true } } },
  });
  if (job) return job.job.number;
  const appt = await db.appointment.findFirst({
    where: {
      plannedDriverId: employeeId, deletedAt: null, status: { in: [...ACTIVE_APPOINTMENT] }, job: { is: null },
      scheduledStart: { lt: end }, scheduledEnd: { gt: start }, ...(except.appointmentId && { id: { not: except.appointmentId } }),
    },
    select: { number: true },
  });
  return appt?.number ?? null;
}

const PART = { MORNING: 'Morning', AFTERNOON: 'Afternoon' } as const;

/** Open bookings + jobs without a driver, and the bookings this driver accepted that wait for confirmation. */
export async function listOffers(employeeId: string, now = offerClock.now()) {
  const day = offerDay(now);
  const appts = await prisma.appointment.findMany({
    where: {
      deletedAt: null, job: { is: null }, scheduledEnd: { gt: now },
      scheduledStart: { gte: day.start, lt: day.end }, // Fix 14: today's bookings only
      OR: [
        { plannedDriverId: null, status: 'CONFIRMED' }, // Fix 14: only confirmed bookings go to drivers
        { plannedDriverId: employeeId, status: { in: [...ACTIVE_APPOINTMENT] } }, // planned for him by the office
      ],
    },
    include: {
      customer: { select: { fullName: true } },
      slotBookings: { where: { releasedAt: null }, include: { vehicle: { select: { registrationNumber: true, name: true } } }, orderBy: [{ serviceDate: 'asc' }, { part: 'asc' }] },
    },
    orderBy: { scheduledStart: 'asc' },
  });
  const jobs = await prisma.movingJob.findMany({
    where: {
      deletedAt: null, status: { in: [...OPEN_JOB] }, scheduledEnd: { gt: now },
      scheduledStart: { gte: day.start, lt: day.end }, // Fix 14: today's jobs only
      assignments: { none: { role: 'DRIVER', status: LIVE_ASSIGNMENT } },
    },
    include: { customer: { select: { fullName: true } }, vehicle: { select: { registrationNumber: true, name: true } } },
    orderBy: { scheduledStart: 'asc' },
  });
  const plannedVehicles = new Map((await prisma.vehicle.findMany({
    where: { id: { in: appts.filter((a) => a.slotBookings.length === 0 && a.plannedVehicleId).map((a) => a.plannedVehicleId!) } },
    select: { id: true, registrationNumber: true, name: true },
  })).map((v) => [v.id, v]));
  const locs = new Map((await prisma.location.findMany({
    where: { id: { in: [...appts, ...jobs].flatMap((x) => [x.pickupLocationId, x.destinationLocationId]) } }, select: { id: true, addressText: true },
  })).map((l) => [l.id, l.addressText]));

  const items = [];
  for (const a of appts) {
    const first = a.slotBookings[0];
    const parts = [...new Set(a.slotBookings.filter((s) => s.serviceDate.getTime() === first?.serviceDate.getTime()).map((s) => PART[s.part as keyof typeof PART]))];
    const v = first?.vehicle ?? (a.plannedVehicleId ? plannedVehicles.get(a.plannedVehicleId) : undefined);
    const mine = a.plannedDriverId === employeeId;
    items.push({
      kind: 'APPOINTMENT' as const, id: a.id, number: a.number, customer: a.customer.fullName,
      schedule: dualDate(a.scheduledStart), start: a.scheduledStart, end: a.scheduledEnd,
      pickup: locs.get(a.pickupLocationId) ?? '', destination: locs.get(a.destinationLocationId) ?? '',
      vehicle: v ? [v.registrationNumber, v.name, ...(parts.length ? [parts.join(' + ')] : [])].join(' · ') : null,
      confirmed: a.status === 'CONFIRMED',
      mine, // accepted by this driver, waiting for the office to confirm
      clash: mine ? null : await driverClash(prisma, employeeId, a.scheduledStart, a.scheduledEnd, { appointmentId: a.id }),
    });
  }
  for (const j of jobs) {
    items.push({
      kind: 'JOB' as const, id: j.id, number: j.number, customer: j.customer.fullName,
      schedule: dualDate(j.scheduledStart), start: j.scheduledStart, end: j.scheduledEnd,
      pickup: locs.get(j.pickupLocationId) ?? '', destination: locs.get(j.destinationLocationId) ?? '',
      vehicle: j.vehicle ? `${j.vehicle.registrationNumber} · ${j.vehicle.name}` : null,
      confirmed: j.status !== 'BOOKED', mine: false,
      clash: await driverClash(prisma, employeeId, j.scheduledStart, j.scheduledEnd, { jobId: j.id }),
    });
  }
  items.sort((x, y) => x.start.getTime() - y.start.getTime());
  return items;
}

const gone = (number: string) => Conflict('OFFER_GONE', `${number} is no longer open (cancelled, finished or already a job)`);
const taken = (number: string) => Conflict('OFFER_TAKEN', `Another driver already accepted ${number}`);
/** Fix 14 */
const notToday = (number: string, start: Date) => {
  const d = dualDate(start);
  return Conflict('NOT_TODAY', `${number} is on ${d.ethiopian.formattedEn} (${d.gregorian}). Drivers can accept it only on that day.`, { date: d.gregorian });
};
const notConfirmed = (number: string) => Conflict('NOT_CONFIRMED', `${number} is not confirmed yet. The office must confirm it first.`);
const clashed = (number: string, other: string) => Conflict('EMPLOYEE_SCHEDULE_CONFLICT', `You already have ${other} at the time of ${number}`, { jobNumber: other });

export async function acceptAppointment(req: Request, employeeId: string, id: string) {
  return financialTx(async (tx) => {
    const a = await tx.appointment.findUnique({ where: { id }, include: { job: { select: { id: true } } } });
    if (!a || a.deletedAt) throw NotFound('Booking');
    if (a.job) {
      // already a job: taken by another driver (the usual race), or a job still without a driver
      const d = await tx.jobAssignment.findFirst({ where: { jobId: a.job.id, role: 'DRIVER', status: LIVE_ASSIGNMENT } });
      if (d && d.employeeId !== employeeId) throw taken(a.number);
      return acceptJobTx(tx, req, employeeId, a.job.id);
    }
    const now = offerClock.now();
    if (!(ACTIVE_APPOINTMENT as readonly string[]).includes(a.status) || a.scheduledEnd <= now) throw gone(a.number);
    if (a.plannedDriverId && a.plannedDriverId !== employeeId) throw taken(a.number);
    if (!onDay(a.scheduledStart, offerDay(now))) throw notToday(a.number, a.scheduledStart); // Fix 14
    if (a.status !== 'CONFIRMED' && a.plannedDriverId !== employeeId) throw notConfirmed(a.number); // Fix 14
    const other = await driverClash(tx, employeeId, a.scheduledStart, a.scheduledEnd, { appointmentId: a.id });
    if (other) throw clashed(a.number, other);
    // conditional update: only if still free (or already mine) — the loser of a race updates 0 rows
    const n = await tx.appointment.updateMany({ where: { id, OR: [{ plannedDriverId: null }, { plannedDriverId: employeeId }] }, data: { plannedDriverId: employeeId } });
    if (n.count === 0) throw taken(a.number);
    await audit(tx, req, 'ACCEPT', 'appointment', a.id, { plannedDriverId: a.plannedDriverId }, { plannedDriverId: employeeId });
    if (a.status !== 'CONFIRMED') return { state: 'WAITING_CONFIRMATION' as const, number: a.number };
    const job = await convertAppointmentTx(tx, req, a.id); // assigns this driver (plannedDriverId)
    return { state: 'JOB' as const, number: a.number, jobId: job.id, jobNumber: job.number };
  });
}

export async function acceptJob(req: Request, employeeId: string, id: string) {
  return financialTx((tx) => acceptJobTx(tx, req, employeeId, id));
}

async function acceptJobTx(tx: Tx, req: Request, employeeId: string, id: string) {
  {
    const j = await tx.movingJob.findUnique({ where: { id } });
    if (!j || j.deletedAt) throw NotFound('Job');
    const now = offerClock.now();
    if (!(OPEN_JOB as readonly string[]).includes(j.status) || j.scheduledEnd <= now) throw gone(j.number);
    const driver = await tx.jobAssignment.findFirst({ where: { jobId: id, role: 'DRIVER', status: LIVE_ASSIGNMENT } });
    if (driver && driver.employeeId !== employeeId) throw taken(j.number);
    if (!driver) {
      if (!onDay(j.scheduledStart, offerDay(now))) throw notToday(j.number, j.scheduledStart); // Fix 14
      const other = await driverClash(tx, employeeId, j.scheduledStart, j.scheduledEnd, { jobId: j.id });
      if (other) throw clashed(j.number, other);
      await assignCrewTx(tx, req, j.id, [{ employeeId, role: 'DRIVER' }]);
      await audit(tx, req, 'ACCEPT', 'moving_job', j.id, null, { driver: employeeId });
    }
    return { state: 'JOB' as const, number: j.number, jobId: j.id, jobNumber: j.number };
  }
}

/** Before the job is started the driver may give it back; it is offered to all drivers again. */
export async function giveBack(req: Request, employeeId: string, kind: 'appointment' | 'job', id: string) {
  return financialTx(async (tx) => {
    if (kind === 'appointment') {
      const a = await tx.appointment.findUnique({ where: { id }, include: { job: { select: { id: true } } } });
      if (!a || a.deletedAt) throw NotFound('Booking');
      if (a.job) return giveBackJob(tx, req, employeeId, a.job.id);
      if (a.plannedDriverId !== employeeId) throw Conflict('NOT_YOURS', `${a.number} is not yours`);
      await tx.appointment.update({ where: { id }, data: { plannedDriverId: null } });
      await audit(tx, req, 'GIVE_BACK', 'appointment', id, { plannedDriverId: employeeId }, { plannedDriverId: null });
      return { number: a.number };
    }
    return giveBackJob(tx, req, employeeId, id);
  });
}

async function giveBackJob(tx: Tx, req: Request, employeeId: string, jobId: string) {
  const j = await tx.movingJob.findUnique({ where: { id: jobId } });
  if (!j || j.deletedAt) throw NotFound('Job');
  const mine = await tx.jobAssignment.findFirst({ where: { jobId, employeeId, role: 'DRIVER', status: LIVE_ASSIGNMENT } });
  if (!mine) throw Conflict('NOT_YOURS', `${j.number} is not yours`);
  if (!(OPEN_JOB as readonly string[]).includes(j.status)) throw Conflict('ALREADY_STARTED', `${j.number} is already started — finish it, or ask the office`);
  await tx.jobAssignment.update({ where: { id: mine.id }, data: { status: 'DECLINED' } });
  if (j.appointmentId) await tx.appointment.update({ where: { id: j.appointmentId }, data: { plannedDriverId: null } });
  if (j.status === 'ASSIGNED') {
    await tx.movingJob.update({ where: { id: jobId }, data: { status: 'CONFIRMED', version: { increment: 1 } } });
    await tx.jobStatusHistory.create({ data: { jobId, fromStatus: 'ASSIGNED', toStatus: 'CONFIRMED', changedById: req.user!.id, occurredAt: new Date(), note: 'The driver gave the job back — offered to all drivers again' } });
  }
  await audit(tx, req, 'GIVE_BACK', 'moving_job', jobId, { driver: employeeId }, { driver: null });
  return { number: j.number };
}

export const driverOffersRouter = Router();
const Params = z.object({ kind: z.enum(['appointment', 'job']), id: z.string().uuid() });

driverOffersRouter.get('/', async (req, res, next) => {
  try { res.json({ items: await listOffers(driverOf(req)) }); } catch (e) { next(e); }
});

driverOffersRouter.post('/:kind/:id/accept', validate({ params: Params }), async (req, res, next) => {
  try {
    const me = driverOf(req);
    res.json(req.params.kind === 'appointment' ? await acceptAppointment(req, me, req.params.id!) : await acceptJob(req, me, req.params.id!));
  } catch (e) { next(e); }
});

driverOffersRouter.post('/:kind/:id/give-back', validate({ params: Params }), async (req, res, next) => {
  try { res.json(await giveBack(req, driverOf(req), req.params.kind as 'appointment' | 'job', req.params.id!)); } catch (e) { next(e); }
});
