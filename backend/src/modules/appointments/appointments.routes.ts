import { Router } from 'express';
import type { Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma, financialTx } from '../../lib/prisma.js';
import { convertAppointmentTx } from '../jobs/jobs.service.js';
import { driverClash, OPEN_JOB } from '../driver-offers/driver-offers.js';
import { EthPhone } from '../customers/customers.routes.js';
import { validate } from '../../middleware/validate.js';
import { requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { audit } from '../../lib/audit.js';
import { BadRequest, Conflict, NotFound } from '../../lib/errors.js';
import { dualDate } from '../../lib/business-time.js';
import { instantFromEthiopian, assertValidEthiopian } from '../../lib/ethiopian-calendar.js';
import { getSetting } from '../settings/settings.service.js';
import { PinnedLocationInput, pinProblems, samePlaceWarning } from '../../lib/location-pin.js';
import { toGregorian } from '../../lib/ethiopian-calendar.js';
import { money, toMoneyString } from '../../lib/money.js';
import { SLOT_PARTS, dateSpan, partsForWindow, slotRange } from '../availability/day-slots.js';
import { releaseSlots, reserveSlots, slotWindows } from '../availability/availability.service.js';

export const appointmentsRouter = Router();

/**
 * The client may send EITHER a canonical UTC instant OR an Ethiopian date + Addis wall time.
 * The server converts to ONE canonical timestamptz. Two independent dates are never stored.
 */
const When = z.union([
  z.object({ scheduledStart: z.string().datetime() }),
  z.object({ ethiopian: z.object({ year: z.number().int(), month: z.number().int().min(1).max(13), day: z.number().int().min(1).max(30) }), localTime: z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/) }),
]);

/**
 * Fix 03: book by vehicle + half-day slot(s) instead of a free time. The server turns the slot into
 * the canonical start/end (Settings → booking.slot_windows) and reserves the vehicle in the same
 * transaction. `days` > 1 for multi-day jobs (e.g. intercity): same parts on consecutive days.
 */
const SlotInput = z.object({
  vehicleId: z.string().uuid(),
  date: z.union([z.string().regex(/^\d{4}-\d{2}-\d{2}$/), z.object({ ethiopian: z.object({ year: z.number().int(), month: z.number().int().min(1).max(13), day: z.number().int().min(1).max(30) }) })]),
  parts: z.array(z.enum(SLOT_PARTS)).min(1).max(2),
  days: z.number().int().min(1).max(14).default(1),
});
type SlotInput = z.infer<typeof SlotInput>;

async function resolveSlot(s: SlotInput) {
  const first = typeof s.date === 'string'
    ? (() => { const [year, month, day] = s.date.split('-').map(Number) as [number, number, number]; return { year, month, day }; })()
    : (assertValidEthiopian(s.date.ethiopian), toGregorian(s.date.ethiopian));
  const last = { ...first };
  const lastDate = new Date(Date.UTC(first.year, first.month - 1, first.day + s.days - 1));
  last.year = lastDate.getUTCFullYear(); last.month = lastDate.getUTCMonth() + 1; last.day = lastDate.getUTCDate();
  const dates = dateSpan(first, last);
  const w = await slotWindows();
  return { dates, start: slotRange(first, s.parts, w).start, end: slotRange(last, s.parts, w).end };
}

/** Fix 01: free text AND a map pin are both required for pickup and destination. */
const LocationInput = PinnedLocationInput;

const CreateAppointment = z.object({
  customerId: z.string().uuid(),
  when: When.optional(),
  slot: SlotInput.optional(),
  durationHours: z.number().min(1).max(72).optional(),
  pickup: LocationInput,
  destination: LocationInput,
  estimatedPrice: z.string().regex(/^\d+(\.\d{1,2})?$/),
  plannedSupervisorId: z.string().uuid().optional(),
  plannedDriverId: z.string().uuid().optional(),
  plannedVehicleId: z.string().uuid().optional(),
  quoteId: z.string().uuid().optional(),
  notes: z.string().max(2000).optional(),
  acknowledgeWarnings: z.boolean().default(false),
}).refine((b) => (b.when ? 1 : 0) + (b.slot ? 1 : 0) === 1, { message: 'Send either `slot` (vehicle + morning/afternoon) or `when`, not both' });

function resolveStart(when: z.infer<typeof When>): Date {
  if ('scheduledStart' in when) return new Date(when.scheduledStart);
  assertValidEthiopian(when.ethiopian);
  const [h, m] = when.localTime.split(':').map(Number) as [number, number];
  return instantFromEthiopian(when.ethiopian, h, m);
}

appointmentsRouter.post('/', requirePermission(P.APPOINTMENTS_WRITE), validate({ body: CreateAppointment }), async (req, res, next) => {
  try {
    const b = req.body as z.infer<typeof CreateAppointment>;
    const slot = b.slot ? await resolveSlot(b.slot) : null;
    const start = slot ? slot.start : resolveStart(b.when!);
    if (start.getTime() < Date.now() - 3600_000) throw BadRequest('IN_PAST', 'Appointment cannot be in the past');
    const hours = b.durationHours ?? (await getSetting<number>('jobs.default_duration_hours', 6));
    const end = slot ? slot.end : new Date(start.getTime() + hours * 3600_000);
    if (b.slot) b.plannedVehicleId = b.slot.vehicleId;

    for (const [label, loc] of [['Pickup', b.pickup], ['Destination', b.destination]] as const) {
      const p = pinProblems(loc.latitude, loc.longitude);
      if (p.length) throw BadRequest('INVALID_PIN', `${label} pin rejected: ${p.join(', ')}`);
    }
    // Soft warnings (returned, not thrown, unless the user has not acknowledged them).
    const warnings: { code: string; message: string }[] = [];
    if (samePlaceWarning(b.pickup, b.destination)) warnings.push({ code: 'SAME_PLACE', message: 'Pickup and destination pins are less than 50 m apart' });
    const sameDayDup = await prisma.appointment.findFirst({
      where: { customerId: b.customerId, deletedAt: null, status: { notIn: ['CANCELLED'] }, scheduledStart: { gte: new Date(start.getTime() - 12 * 3600_000), lt: new Date(start.getTime() + 12 * 3600_000) } },
    });
    if (sameDayDup) warnings.push({ code: 'POSSIBLE_DUPLICATE', message: `Customer already has ${sameDayDup.number} around this time` });
    for (const [field, label] of [['plannedDriverId', 'Driver'], ['plannedSupervisorId', 'Supervisor']] as const) {
      const empId = b[field];
      if (!empId) continue;
      const clash = await prisma.jobAssignment.findFirst({ where: { employeeId: empId, status: { notIn: ['DECLINED', 'REMOVED'] }, windowStart: { lt: end }, windowEnd: { gt: start } }, include: { job: true } });
      if (clash) warnings.push({ code: 'EMPLOYEE_CONFLICT', message: `${label} is on ${clash.job.number} at that time` });
    }
    if (b.plannedVehicleId && !b.slot) { // slot bookings are checked by reserveSlots (hard rule, not a warning)
      const v = await prisma.vehicle.findUnique({ where: { id: b.plannedVehicleId } });
      if (!v) throw NotFound('Vehicle');
      if (v.status === 'UNDER_MAINTENANCE' || v.status === 'INACTIVE') warnings.push({ code: 'VEHICLE_UNAVAILABLE', message: `${v.registrationNumber} is ${v.status}` });
      const clash = await prisma.movingJob.findFirst({ where: { vehicleId: v.id, status: { notIn: ['CANCELLED', 'COMPLETED'] }, scheduledStart: { lt: end }, scheduledEnd: { gt: start } } });
      if (clash) warnings.push({ code: 'VEHICLE_CONFLICT', message: `${v.registrationNumber} is booked for ${clash.number}` });
    }
    if (warnings.length && !b.acknowledgeWarnings) throw Conflict('SCHEDULING_WARNINGS', 'Please review the warnings', warnings);

    const appt = await prisma.$transaction(async (tx) => {
      const [pickup, destination] = await Promise.all([
        tx.location.create({ data: { ...b.pickup, pinnedById: req.user!.id } }),
        tx.location.create({ data: { ...b.destination, pinnedById: req.user!.id } }),
      ]);
      const a = await tx.appointment.create({
        data: {
          customerId: b.customerId, quoteId: b.quoteId, scheduledStart: start, scheduledEnd: end,
          pickupLocationId: pickup.id, destinationLocationId: destination.id, estimatedPrice: b.estimatedPrice,
          plannedSupervisorId: b.plannedSupervisorId, plannedDriverId: b.plannedDriverId, plannedVehicleId: b.plannedVehicleId,
          notes: b.notes, createdById: req.user!.id,
        },
      });
      if (b.slot && slot) await reserveSlots(tx, req, { appointmentId: a.id, vehicleId: b.slot.vehicleId, dates: slot.dates, parts: b.slot.parts });
      await audit(tx, req, 'CREATE', 'appointment', a.id, null, a);
      return a;
    });
    res.status(201).json({ ...appt, schedule: dualDate(appt.scheduledStart), warnings });
  } catch (e) { next(e); }
});

/** Calendar feed for day/week/month views; each item carries both calendar representations. */
appointmentsRouter.get('/calendar', requirePermission(P.APPOINTMENTS_READ_ALL),
  validate({ query: z.object({ from: z.string().datetime(), to: z.string().datetime() }) }),
  async (req, res, next) => {
    try {
      const items = await prisma.appointment.findMany({
        where: { deletedAt: null, scheduledStart: { gte: new Date(String(req.query.from)), lt: new Date(String(req.query.to)) } },
        include: { customer: { select: { fullName: true, primaryPhone: true } }, job: { select: { id: true, number: true, status: true } } },
        orderBy: { scheduledStart: 'asc' },
      });
      res.json(items.map((a) => ({ ...a, schedule: dualDate(a.scheduledStart) })));
    } catch (e) { next(e); }
  });

appointmentsRouter.post('/:id/reschedule', requirePermission(P.APPOINTMENTS_WRITE),
  validate({
    params: z.object({ id: z.string().uuid() }),
    body: z.object({ when: When.optional(), slot: SlotInput.optional(), reason: z.string().min(3) }).refine((b) => (b.when ? 1 : 0) + (b.slot ? 1 : 0) === 1, { message: 'Send either `slot` or `when`' }),
  }),
  async (req, res, next) => {
    try {
      const slot = req.body.slot ? await resolveSlot(req.body.slot) : null;
      const out = await prisma.$transaction(async (tx) => {
        const a = await tx.appointment.findUnique({ where: { id: req.params.id } });
        if (!a) throw NotFound('Appointment');
        // Fix 08: an appointment the system cancelled because its day passed can be given a new date
        const autoCancelled = a.status === 'CANCELLED' && a.autoCloseKind === 'AUTO_CANCELLED_NOT_STARTED';
        if (!autoCancelled && ['CANCELLED', 'COMPLETED', 'CONVERTED_TO_JOB'].includes(a.status)) throw Conflict('INVALID_STATE', `Appointment is ${a.status}`);
        const hasSlots = (await tx.vehicleSlotBooking.count({ where: { appointmentId: a.id, releasedAt: null } })) > 0;
        if (hasSlots && !slot) throw Conflict('USE_SLOT', 'This booking holds a vehicle slot — reschedule it by choosing a new vehicle slot');
        let start: Date, end: Date;
        if (slot) {
          await releaseSlots(tx, a.id, 'RESCHEDULED');
          await reserveSlots(tx, req, { appointmentId: a.id, vehicleId: req.body.slot.vehicleId, dates: slot.dates, parts: req.body.slot.parts });
          ({ start, end } = slot);
        } else {
          start = resolveStart(req.body.when);
          end = new Date(start.getTime() + (a.scheduledEnd.getTime() - a.scheduledStart.getTime()));
        }
        const u = await tx.appointment.update({
          where: { id: a.id },
          data: { scheduledStart: start, scheduledEnd: end, status: 'RESCHEDULED', rescheduleCount: { increment: 1 }, reminderSentAt: null, autoClosedAt: null, autoCloseKind: null, cancellationReason: null, ...(slot ? { plannedVehicleId: req.body.slot.vehicleId } : {}) },
        });
        await audit(tx, req, 'RESCHEDULE', 'appointment', a.id, { scheduledStart: a.scheduledStart }, { scheduledStart: start, reason: req.body.reason });
        return u;
      });
      res.json({ ...out, schedule: dualDate(out.scheduledStart) });
    } catch (e) { next(e); }
  });

/** Fix 03: cancelling frees the vehicle slots immediately (the calendar turns green again). */
appointmentsRouter.post('/:id/cancel', requirePermission(P.APPOINTMENTS_WRITE),
  validate({ params: z.object({ id: z.string().uuid() }), body: z.object({ reason: z.string().trim().min(3).max(500) }) }),
  async (req, res, next) => {
    try {
      const out = await prisma.$transaction(async (tx) => {
        const a = await tx.appointment.findUnique({ where: { id: req.params.id } });
        if (!a) throw NotFound('Appointment');
        if (['CANCELLED', 'COMPLETED', 'CONVERTED_TO_JOB'].includes(a.status)) throw Conflict('INVALID_STATE', `Appointment is ${a.status}`);
        await releaseSlots(tx, a.id, 'CANCELLED');
        const u = await tx.appointment.update({ where: { id: a.id }, data: { status: 'CANCELLED', cancellationReason: req.body.reason } });
        await audit(tx, req, 'CANCEL', 'appointment', a.id, { status: a.status }, { status: 'CANCELLED', reason: req.body.reason });
        return u;
      });
      res.json(out);
    } catch (e) { next(e); }
  });

const ADDIS_MS = 3 * 3600_000;
const addisDate = (d: Date) => { const l = new Date(d.getTime() + ADDIS_MS); return { year: l.getUTCFullYear(), month: l.getUTCMonth() + 1, day: l.getUTCDate() }; };

/**
 * PENDING / RESCHEDULED → CONFIRMED (the "Confirm" button on the card, list and calendar alike).
 * Fix 13: if a driver already accepted the booking, confirming makes it his job at once ("My jobs").
 * If he has meanwhile taken other work at that time (e.g. after a reschedule), the booking is offered
 * to all drivers again instead.
 */
appointmentsRouter.post('/:id/confirm', requirePermission(P.APPOINTMENTS_WRITE), validate({ params: z.object({ id: z.string().uuid() }) }), async (req, res, next) => {
  try {
    const out = await financialTx(async (tx) => {
      const a = await tx.appointment.findUnique({ where: { id: req.params.id }, include: { job: { select: { id: true } } } });
      if (!a || a.deletedAt) throw NotFound('Appointment');
      if (a.status === 'CONFIRMED') return { appointment: a, job: null, driverReleased: false }; // idempotent
      if (!['PENDING', 'RESCHEDULED'].includes(a.status)) throw Conflict('INVALID_STATE', `Appointment is ${a.status}`);
      let u = await tx.appointment.update({ where: { id: a.id }, data: { status: 'CONFIRMED' } });
      await audit(tx, req, 'CONFIRM', 'appointment', a.id, { status: a.status }, { status: 'CONFIRMED' });
      let job: { id: string; number: string } | null = null;
      let driverReleased = false;
      if (a.plannedDriverId && !a.job) {
        if (await driverClash(tx, a.plannedDriverId, a.scheduledStart, a.scheduledEnd, { appointmentId: a.id })) {
          u = await tx.appointment.update({ where: { id: a.id }, data: { plannedDriverId: null } });
          driverReleased = true;
        } else {
          const j = await convertAppointmentTx(tx, req, a.id);
          job = { id: j.id, number: j.number };
        }
      }
      return { appointment: u, job, driverReleased };
    });
    res.json({ ...out.appointment, schedule: dualDate(out.appointment.scheduledStart), job: out.job, driverReleased: out.driverReleased });
  } catch (e) { next(e); }
});

/**
 * Fix 06 — put an appointment that has NO truck slot (created with a plain time, or before Fix 03)
 * onto the truck board, keeping its agreed time. Parts default to the half-days its time covers;
 * multi-day appointments reserve every day they span. Race-proof like every reservation.
 */
appointmentsRouter.post('/:id/assign-truck', requirePermission(P.APPOINTMENTS_WRITE),
  validate({ params: z.object({ id: z.string().uuid() }), body: z.object({ vehicleId: z.string().uuid(), parts: z.array(z.enum(SLOT_PARTS)).min(1).max(2).optional() }) }),
  async (req, res, next) => {
    try {
      const out = await prisma.$transaction(async (tx) => {
        const a = await tx.appointment.findUnique({ where: { id: req.params.id } });
        if (!a || a.deletedAt) throw NotFound('Appointment');
        if (!['PENDING', 'CONFIRMED', 'RESCHEDULED'].includes(a.status)) throw Conflict('INVALID_STATE', `Appointment is ${a.status}`);
        if ((await tx.vehicleSlotBooking.count({ where: { appointmentId: a.id, releasedAt: null } })) > 0) {
          throw Conflict('ALREADY_ON_TRUCK', 'This appointment already has a truck — use Reschedule to change it');
        }
        const dates = dateSpan(addisDate(a.scheduledStart), addisDate(new Date(a.scheduledEnd.getTime() - 1)));
        const parts = req.body.parts ?? partsForWindow(a.scheduledStart, a.scheduledEnd);
        await reserveSlots(tx, req, { appointmentId: a.id, vehicleId: req.body.vehicleId, dates, parts });
        return tx.appointment.update({ where: { id: a.id }, data: { plannedVehicleId: req.body.vehicleId } });
      });
      res.json({ ...out, schedule: dualDate(out.scheduledStart) });
    } catch (e) { next(e); }
  });


// ==================================================================================================
// Fix 14 — the office opens a booking and EDITS it (another day / truck / half-day, price, customer
// name and phone, pickup, destination, notes) or DELETES it. Admin and dispatcher (appointments.write).
// ==================================================================================================

const Money = z.string().regex(/^\d+(\.\d{1,2})?$/).refine((v) => Number(v) > 0, 'The price must be more than 0');
const Id = z.object({ id: z.string().uuid() });
const STARTED = (jobStatus: string) => !(OPEN_JOB as readonly string[]).includes(jobStatus) && jobStatus !== 'CANCELLED';
const ymdOf = (d: { year: number; month: number; day: number }) => `${d.year}-${String(d.month).padStart(2, '0')}-${String(d.day).padStart(2, '0')}`;

/** Why a booking cannot be edited / deleted (null = it can). */
function lockReason(a: { status: string; autoCloseKind: string | null; job: { number: string; status: string } | null }): string | null {
  if (a.job && STARTED(a.job.status)) return `${a.job.number} has started — it can no longer be changed here`;
  if (a.job?.status === 'CANCELLED') return `${a.job.number} is cancelled`;
  if (a.status === 'COMPLETED') return 'The move is completed';
  if (a.status === 'CANCELLED' && a.autoCloseKind !== 'AUTO_CANCELLED_NOT_STARTED') return 'The booking is cancelled';
  return null;
}

/** Everything the Edit screen needs (current values). */
appointmentsRouter.get('/:id', requirePermission(P.APPOINTMENTS_READ_ALL), validate({ params: Id }), async (req, res, next) => {
  try {
    const a = await prisma.appointment.findUnique({
      where: { id: req.params.id },
      include: {
        customer: { select: { id: true, fullName: true, primaryPhone: true } },
        job: { select: { id: true, number: true, status: true, assignments: { where: { role: 'DRIVER', status: { notIn: ['DECLINED', 'REMOVED'] } }, select: { employee: { select: { fullName: true } } } } } },
        slotBookings: { where: { releasedAt: null }, orderBy: [{ serviceDate: 'asc' }, { part: 'asc' }] },
      },
    });
    if (!a || a.deletedAt) throw NotFound('Appointment');
    const [pickup, destination] = await Promise.all([prisma.location.findUniqueOrThrow({ where: { id: a.pickupLocationId } }), prisma.location.findUniqueOrThrow({ where: { id: a.destinationLocationId } })]);
    const days = [...new Set(a.slotBookings.map((s) => s.serviceDate.toISOString().slice(0, 10)))];
    const first = a.slotBookings[0];
    const planned = a.plannedDriverId ? await prisma.employee.findUnique({ where: { id: a.plannedDriverId }, select: { fullName: true } }) : null;
    const locked = lockReason(a);
    const pin = (l: typeof pickup) => ({ addressText: l.addressText, latitude: Number(l.latitude), longitude: Number(l.longitude), pinSource: l.pinSource });
    res.json({
      id: a.id, number: a.number, status: a.status, schedule: dualDate(a.scheduledStart), start: a.scheduledStart, end: a.scheduledEnd,
      customer: a.customer, estimatedPrice: toMoneyString(money(a.estimatedPrice.toString())), notes: a.notes,
      pickup: pin(pickup), destination: pin(destination),
      slot: first ? { vehicleId: first.vehicleId, date: days[0], parts: [...new Set(a.slotBookings.filter((s) => s.serviceDate.getTime() === first.serviceDate.getTime()).map((s) => s.part))], days: days.length } : null,
      date: ymdOf(addisDate(a.scheduledStart)),
      job: a.job ? { id: a.job.id, number: a.job.number, status: a.job.status } : null,
      driver: a.job?.assignments[0]?.employee.fullName ?? planned?.fullName ?? null,
      canEdit: locked === null, canDelete: locked === null, lockedReason: locked,
    });
  } catch (e) { next(e); }
});

const EditAppointment = z.object({
  slot: SlotInput.optional(), // another day / truck / half-day / number of days
  estimatedPrice: Money.optional(),
  customerName: z.string().trim().min(2).max(200).optional(), // changes the customer's name everywhere
  customerPhone: EthPhone.optional(),
  pickup: LocationInput.optional(),
  destination: LocationInput.optional(),
  notes: z.string().max(2000).nullable().optional(),
  /** when it moves: true = the customer agreed the new date (stays CONFIRMED), false = waits for Confirm */
  confirmed: z.boolean().optional(),
  reason: z.string().trim().max(500).optional(),
}).refine((b) => Object.keys(b).some((k) => !['confirmed', 'reason'].includes(k)), { message: 'Nothing to change' });

/**
 * PATCH /appointments/:id — edit a booking that has not started.
 * Moving it to ANOTHER DAY removes its driver: drivers accept bookings on their day only, so it is
 * offered to all drivers again on the new day. A booking that is already a job (accepted today, not
 * started) moves together with its job.
 */
appointmentsRouter.patch('/:id', requirePermission(P.APPOINTMENTS_WRITE), validate({ params: Id, body: EditAppointment }), async (req, res, next) => {
  try {
    const b = req.body as z.infer<typeof EditAppointment>;
    const slot = b.slot ? await resolveSlot(b.slot) : null;
    if (slot && slot.start.getTime() < Date.now() - 3600_000) throw BadRequest('IN_PAST', 'The new date is in the past');
    for (const [label, loc] of [['Pickup', b.pickup], ['Destination', b.destination]] as const) {
      const pr = loc ? pinProblems(loc.latitude, loc.longitude) : [];
      if (pr.length) throw BadRequest('INVALID_PIN', `${label} pin rejected: ${pr.join(', ')}`);
    }
    const out = await financialTx(async (tx) => {
      const a = await tx.appointment.findUnique({ where: { id: req.params.id }, include: { job: true, customer: true } });
      if (!a || a.deletedAt) throw NotFound('Appointment');
      const locked = lockReason(a);
      if (locked) throw Conflict(a.job && STARTED(a.job.status) ? 'ALREADY_STARTED' : 'INVALID_STATE', locked);
      const before = { scheduledStart: a.scheduledStart, estimatedPrice: a.estimatedPrice.toString(), customer: a.customer.fullName, phone: a.customer.primaryPhone, notes: a.notes };
      const data: Prisma.AppointmentUncheckedUpdateInput = {};
      const jobData: Prisma.MovingJobUncheckedUpdateInput = {};
      let driverReleased = false;

      // ---- customer name / phone (the customer record) ---------------------------------------
      if (b.customerName !== undefined || b.customerPhone !== undefined) {
        await tx.customer.update({ where: { id: a.customerId }, data: { ...(b.customerName !== undefined && { fullName: b.customerName }), ...(b.customerPhone !== undefined && { primaryPhone: b.customerPhone }) } });
      }
      // ---- price, notes, places ----------------------------------------------------------------
      if (b.estimatedPrice !== undefined) { data.estimatedPrice = b.estimatedPrice; jobData.agreedPrice = b.estimatedPrice; }
      if (b.notes !== undefined) { data.notes = b.notes; jobData.notes = b.notes; }
      for (const [field, loc] of [['pickupLocationId', b.pickup], ['destinationLocationId', b.destination]] as const) {
        if (!loc) continue;
        const l = await tx.location.create({ data: { ...loc, pinnedById: req.user!.id } }); // new row: the old pin stays in history
        data[field] = l.id; jobData[field] = l.id;
      }
      // ---- another day / truck / half-day ------------------------------------------------------
      if (b.slot && slot) {
        await releaseSlots(tx, a.id, 'RESCHEDULED');
        await reserveSlots(tx, req, { appointmentId: a.id, vehicleId: b.slot.vehicleId, dates: slot.dates, parts: b.slot.parts });
        if (a.job) await tx.vehicleSlotBooking.updateMany({ where: { appointmentId: a.id, releasedAt: null }, data: { jobId: a.job.id } });
        const moved = slot.start.getTime() !== a.scheduledStart.getTime() || slot.end.getTime() !== a.scheduledEnd.getTime();
        const otherDay = ymdOf(addisDate(slot.start)) !== ymdOf(addisDate(a.scheduledStart));
        Object.assign(data, { scheduledStart: slot.start, scheduledEnd: slot.end, plannedVehicleId: b.slot.vehicleId });
        Object.assign(jobData, { scheduledStart: slot.start, scheduledEnd: slot.end, vehicleId: b.slot.vehicleId });
        if (moved) {
          data.rescheduleCount = { increment: 1 };
          data.reminderSentAt = null; data.autoClosedAt = null; data.autoCloseKind = null; data.cancellationReason = null;
          if (!a.job) data.status = (b.confirmed ?? a.status === 'CONFIRMED') ? 'CONFIRMED' : 'RESCHEDULED';
          // the driver keeps it only on the same day and if he is free at the new time
          const keep = !otherDay && a.plannedDriverId && !(await driverClash(tx, a.plannedDriverId, slot.start, slot.end, { appointmentId: a.id }));
          if (a.plannedDriverId && !keep) { data.plannedDriverId = null; driverReleased = true; }
        }
        if (a.job && moved) {
          // the job's crew: removed on another day (or when busy then); otherwise their time window moves
          const crew = await tx.jobAssignment.findMany({ where: { jobId: a.job.id, status: { notIn: ['DECLINED', 'REMOVED'] } } });
          for (const c of crew) {
            const busy = otherDay || (await driverClash(tx, c.employeeId, slot.start, slot.end, { jobId: a.job.id, appointmentId: a.id }));
            if (busy) { await tx.jobAssignment.update({ where: { id: c.id }, data: { status: 'REMOVED' } }); if (c.role === 'DRIVER') driverReleased = true; }
          }
          for (const c of crew) await tx.jobAssignment.updateMany({ where: { id: c.id, status: { notIn: ['DECLINED', 'REMOVED'] } }, data: { windowStart: slot.start, windowEnd: slot.end } });
          const hasDriver = await tx.jobAssignment.count({ where: { jobId: a.job.id, role: 'DRIVER', status: { notIn: ['DECLINED', 'REMOVED'] } } });
          if (!hasDriver && a.job.status === 'ASSIGNED') {
            await tx.movingJob.update({ where: { id: a.job.id }, data: { status: 'CONFIRMED' } });
            await tx.jobStatusHistory.create({ data: { jobId: a.job.id, fromStatus: 'ASSIGNED', toStatus: 'CONFIRMED', changedById: req.user!.id, occurredAt: new Date(), note: `Moved to ${dualDate(slot.start).gregorian} — offered to the drivers on that day` } });
          }
          data.plannedDriverId = null;
        }
      }
      if (a.job && Object.keys(jobData).length) await tx.movingJob.update({ where: { id: a.job.id }, data: { ...jobData, version: { increment: 1 } } });
      const u = await tx.appointment.update({ where: { id: a.id }, data, include: { customer: { select: { fullName: true, primaryPhone: true } } } });
      await audit(tx, req, 'UPDATE', 'appointment', a.id, before, { ...b, reason: b.reason ?? null, driverReleased });
      return { u, driverReleased, job: a.job ? { id: a.job.id, number: a.job.number } : null };
    });
    res.json({ ...out.u, schedule: dualDate(out.u.scheduledStart), driverReleased: out.driverReleased, job: out.job });
  } catch (e) { next(e); }
});

/**
 * DELETE /appointments/:id {reason} — the booking will not take place: it disappears from the
 * calendar and from the drivers, and its truck becomes free. A job made from it that has not started
 * is cancelled with it. Refused once the move started, or when money was received for it (record the
 * refund first, or move it to another day instead).
 */
appointmentsRouter.delete('/:id', requirePermission(P.APPOINTMENTS_WRITE),
  validate({ params: Id, body: z.object({ reason: z.string().trim().min(3).max(500) }) }),
  async (req, res, next) => {
    try {
      const out = await financialTx(async (tx) => {
        const a = await tx.appointment.findUnique({ where: { id: req.params.id }, include: { job: true } });
        if (!a) throw NotFound('Appointment');
        if (a.deletedAt) return { number: a.number, alreadyDeleted: true }; // idempotent
        if (a.job && STARTED(a.job.status)) throw Conflict('ALREADY_STARTED', `${a.job.number} has started — it cannot be deleted`);
        if (a.status === 'COMPLETED') throw Conflict('INVALID_STATE', 'The move is completed');
        const received = await tx.payment.findMany({ where: { OR: [{ appointmentId: a.id }, ...(a.job ? [{ jobId: a.job.id }] : [])], reversalOfId: null, status: { notIn: ['REJECTED', 'VOIDED'] } } });
        const reversed = new Set((await tx.payment.findMany({ where: { reversalOfId: { in: received.map((x) => x.id) } }, select: { reversalOfId: true } })).map((x) => x.reversalOfId));
        const paid = received.find((x) => !reversed.has(x.id));
        if (paid) throw Conflict('HAS_PAYMENTS', `Money was received for ${a.number} (${paid.receiptNumber}). Record the refund first, or move the booking to another day instead.`);
        await releaseSlots(tx, a.id, 'CANCELLED');
        const now = new Date();
        if (a.job && a.job.status !== 'CANCELLED') {
          await tx.jobAssignment.updateMany({ where: { jobId: a.job.id, status: { notIn: ['DECLINED', 'REMOVED'] } }, data: { status: 'REMOVED' } });
          await tx.movingJob.update({ where: { id: a.job.id }, data: { status: 'CANCELLED', cancellationReason: req.body.reason, deletedAt: now, version: { increment: 1 } } });
          await tx.jobStatusHistory.create({ data: { jobId: a.job.id, fromStatus: a.job.status, toStatus: 'CANCELLED', changedById: req.user!.id, occurredAt: now, note: `Booking ${a.number} deleted: ${req.body.reason}` } });
        }
        await tx.appointment.update({ where: { id: a.id }, data: { status: 'CANCELLED', cancellationReason: req.body.reason, plannedDriverId: null, deletedAt: now } });
        await audit(tx, req, 'DELETE', 'appointment', a.id, { status: a.status }, { deleted: true, reason: req.body.reason });
        return { number: a.number, alreadyDeleted: false };
      });
      res.json({ deleted: true, ...out });
    } catch (e) { next(e); }
  });
