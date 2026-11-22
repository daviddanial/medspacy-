import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma.js';
import { validate } from '../../middleware/validate.js';
import { requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { audit } from '../../lib/audit.js';
import { BadRequest, Conflict, NotFound } from '../../lib/errors.js';
import { dualDate } from '../../lib/business-time.js';
import { instantFromEthiopian, assertValidEthiopian } from '../../lib/ethiopian-calendar.js';
import { getSetting } from '../settings/settings.service.js';
import { PinnedLocationInput, pinProblems, samePlaceWarning } from '../../lib/location-pin.js';

export const appointmentsRouter = Router();

/**
 * The client may send EITHER a canonical UTC instant OR an Ethiopian date + Addis wall time.
 * The server converts to ONE canonical timestamptz. Two independent dates are never stored.
 */
const When = z.union([
  z.object({ scheduledStart: z.string().datetime() }),
  z.object({ ethiopian: z.object({ year: z.number().int(), month: z.number().int().min(1).max(13), day: z.number().int().min(1).max(30) }), localTime: z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/) }),
]);

/** Fix 01: free text AND a map pin are both required for pickup and destination. */
const LocationInput = PinnedLocationInput;

const CreateAppointment = z.object({
  customerId: z.string().uuid(),
  when: When,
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
});

function resolveStart(when: z.infer<typeof When>): Date {
  if ('scheduledStart' in when) return new Date(when.scheduledStart);
  assertValidEthiopian(when.ethiopian);
  const [h, m] = when.localTime.split(':').map(Number) as [number, number];
  return instantFromEthiopian(when.ethiopian, h, m);
}

appointmentsRouter.post('/', requirePermission(P.APPOINTMENTS_WRITE), validate({ body: CreateAppointment }), async (req, res, next) => {
  try {
    const b = req.body as z.infer<typeof CreateAppointment>;
    const start = resolveStart(b.when);
    if (start.getTime() < Date.now() - 3600_000) throw BadRequest('IN_PAST', 'Appointment cannot be in the past');
    const hours = b.durationHours ?? (await getSetting<number>('jobs.default_duration_hours', 6));
    const end = new Date(start.getTime() + hours * 3600_000);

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
    if (b.plannedVehicleId) {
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
      await audit(tx, req, 'CREATE', 'appointment', a.id, null, a);
      return a;
    });
    res.status(201).json({ ...appt, schedule: dualDate(appt.scheduledStart), warnings });
  } catch (e) { next(e); }
});

/** Calendar feed for day/week/month views; each item carries both calendar representations. */
/** Dispatcher work queue: recent appointments with customer and converted job. */
appointmentsRouter.get('/', requirePermission(P.APPOINTMENTS_READ_ALL),
  validate({ query: z.object({ status: z.string().optional(), take: z.coerce.number().int().min(1).max(100).default(50) }) }),
  async (req, res, next) => {
    try {
      const q = req.query as unknown as { status?: string; take: number };
      const rows = await prisma.appointment.findMany({
        where: { deletedAt: null, ...(q.status ? { status: q.status as never } : {}) },
        include: { customer: true, job: { select: { id: true, number: true, status: true } } },
        orderBy: { scheduledStart: 'asc' }, take: q.take,
      });
      const locs = await prisma.location.findMany({
        where: { id: { in: rows.flatMap((r) => [r.pickupLocationId, r.destinationLocationId]) } },
      });
      const byId = new Map(locs.map((l) => [l.id, l]));
      res.json(rows.map((a) => ({
        id: a.id, number: a.number, status: a.status, scheduledStart: a.scheduledStart,
        estimatedPrice: a.estimatedPrice, notes: a.notes,
        customer: { id: a.customer.id, fullName: a.customer.fullName, primaryPhone: a.customer.primaryPhone },
        pickup: byId.get(a.pickupLocationId), destination: byId.get(a.destinationLocationId),
        plannedDriverId: a.plannedDriverId, job: a.job,
      })));
    } catch (e) { next(e); }
  });

/** Active drivers for the dispatcher's assignment dropdown. */
appointmentsRouter.get('/drivers', requirePermission(P.EMPLOYEES_READ_ALL), async (_req, res, next) => {
  try {
    const drivers = await prisma.employee.findMany({
      where: { deletedAt: null, isActive: true, primaryRole: 'DRIVER' },
      select: { id: true, fullName: true, phone: true }, orderBy: { fullName: 'asc' },
    });
    res.json(drivers);
  } catch (e) { next(e); }
});

const ConfirmAppointment = z.object({
  driverEmployeeId: z.string().uuid(),
  supervisorEmployeeId: z.string().uuid().optional(),
  vehicleId: z.string().uuid().optional(),
});

/** Dispatcher confirms: attach planned crew, then create the job and assignments atomically. */
appointmentsRouter.post('/:id/confirm', requirePermission(P.APPOINTMENTS_WRITE),
  validate({ params: z.object({ id: z.string().uuid() }), body: ConfirmAppointment }),
  async (req, res, next) => {
    try {
      const b = req.body as z.infer<typeof ConfirmAppointment>;
      const appt = await prisma.appointment.findUnique({ where: { id: req.params.id }, include: { job: true } });
      if (!appt || appt.deletedAt) throw NotFound('Appointment');
      if (appt.job) throw Conflict('ALREADY_CONFIRMED', `Already converted to ${appt.job.number}`);
      if (appt.status === 'CANCELLED') throw Conflict('APPOINTMENT_CANCELLED', 'Appointment is cancelled');
      const driver = await prisma.employee.findFirst({ where: { id: b.driverEmployeeId, deletedAt: null, isActive: true, primaryRole: 'DRIVER' } });
      if (!driver) throw BadRequest('INVALID_DRIVER', 'Select an active driver');
      if (b.supervisorEmployeeId) {
        const sup = await prisma.employee.findFirst({ where: { id: b.supervisorEmployeeId, deletedAt: null, isActive: true } });
        if (!sup) throw BadRequest('INVALID_SUPERVISOR', 'Select an active supervisor');
      }
      await prisma.appointment.update({
        where: { id: appt.id },
        data: { status: 'CONFIRMED', plannedDriverId: b.driverEmployeeId, plannedSupervisorId: b.supervisorEmployeeId, plannedVehicleId: b.vehicleId },
      });
      const { convertAppointment } = await import('../jobs/jobs.service.js');
      let job;
      try {
        job = await convertAppointment(req, appt.id, { serviceType: 'LOCAL_MOVE' });
      } catch (e) {
        await prisma.appointment.update({
          where: { id: appt.id },
          data: { status: appt.status, plannedDriverId: appt.plannedDriverId, plannedSupervisorId: appt.plannedSupervisorId, plannedVehicleId: appt.plannedVehicleId },
        });
        throw e;
      }
      res.status(201).json({ appointmentId: appt.id, jobId: job.id, jobNumber: job.number, driver: driver.fullName });
    } catch (e) { next(e); }
  });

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
  validate({ params: z.object({ id: z.string().uuid() }), body: z.object({ when: When, reason: z.string().min(3) }) }),
  async (req, res, next) => {
    try {
      const start = resolveStart(req.body.when);
      const out = await prisma.$transaction(async (tx) => {
        const a = await tx.appointment.findUnique({ where: { id: req.params.id } });
        if (!a) throw NotFound('Appointment');
        if (['CANCELLED', 'COMPLETED', 'CONVERTED_TO_JOB'].includes(a.status)) throw Conflict('INVALID_STATE', `Appointment is ${a.status}`);
        const dur = a.scheduledEnd.getTime() - a.scheduledStart.getTime();
        const u = await tx.appointment.update({ where: { id: a.id }, data: { scheduledStart: start, scheduledEnd: new Date(start.getTime() + dur), status: 'RESCHEDULED', rescheduleCount: { increment: 1 }, reminderSentAt: null } });
        await audit(tx, req, 'RESCHEDULE', 'appointment', a.id, { scheduledStart: a.scheduledStart }, { scheduledStart: start, reason: req.body.reason });
        return u;
      });
      res.json({ ...out, schedule: dualDate(out.scheduledStart) });
    } catch (e) { next(e); }
  });
