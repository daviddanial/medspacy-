import type { Request } from 'express';
import { prisma, type Tx } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { Conflict, NotFound } from '../../lib/errors.js';
import { assertJobAccess } from '../../middleware/rbac.js';
import { dateSpan, partsForWindow } from '../availability/day-slots.js';
import { reserveSlots, } from '../availability/availability.service.js';

const ADDIS_MS = 3 * 3600_000;
const addisDate = (d: Date) => {
  const l = new Date(d.getTime() + ADDIS_MS);
  return { year: l.getUTCFullYear(), month: l.getUTCMonth() + 1, day: l.getUTCDate() };
};

export interface VehicleChoice {
  id: string;
  registrationNumber: string;
  name: string;
  available: boolean;
  reason: string | null;
}

/**
 * Fix 10 — which trucks can be chosen for a job. Capacity is per truck, never per driver:
 * a truck is unavailable if another open job overlaps it, a maintenance block covers it,
 * or an appointment already holds either half-day.
 */
export async function vehicleAvailability(tx: Tx, jobId: string): Promise<{ dates: ReturnType<typeof dateSpan>; parts: string[]; vehicles: VehicleChoice[] }> {
  const job = await tx.movingJob.findUnique({ where: { id: jobId } });
  if (!job) throw NotFound('Job');
  const dates = dateSpan(addisDate(job.scheduledStart), addisDate(new Date(job.scheduledEnd.getTime() - 1)));
  const parts = partsForWindow(job.scheduledStart, job.scheduledEnd);
  const dateObjs = dates.map((d) => new Date(Date.UTC(d.year, d.month - 1, d.day)));
  const vehicles = await tx.vehicle.findMany({ where: { isActive: true, deletedAt: null, status: { notIn: ['INACTIVE', 'UNDER_MAINTENANCE'] } }, orderBy: { name: 'asc' } });
  const ids = vehicles.map((v) => v.id);
  if (!ids.length) return { dates, parts, vehicles: [] };
  const [blocks, otherJobs, slots] = await Promise.all([
    tx.vehicleBlock.findMany({
      where: { vehicleId: { in: ids }, removedAt: null, fromDate: { lte: dateObjs[dateObjs.length - 1]! }, toDate: { gte: dateObjs[0]! }, OR: [{ part: null }, { part: { in: parts as never[] } }] },
      select: { vehicleId: true, reason: true },
    }),
    tx.movingJob.findMany({
      where: { vehicleId: { in: ids }, id: { not: job.id }, deletedAt: null, status: { notIn: ['COMPLETED', 'CANCELLED'] }, scheduledStart: { lt: job.scheduledEnd }, scheduledEnd: { gt: job.scheduledStart } },
      select: { vehicleId: true, number: true },
    }),
    tx.vehicleSlotBooking.findMany({
      where: { vehicleId: { in: ids }, releasedAt: null, serviceDate: { in: dateObjs }, part: { in: parts as never[] } },
      include: { appointment: { select: { number: true } } },
    }),
  ]);
  const blocked = new Map(blocks.map((b) => [b.vehicleId, `Blocked: ${b.reason}`]));
  const busyJob = new Map(otherJobs.map((j) => [j.vehicleId!, `On ${j.number}`]));
  const booked = new Map(slots.map((s) => [s.vehicleId, `${s.part === 'MORNING' ? 'Morning' : 'Afternoon'} booked on ${s.appointment.number}`]));
  return {
    dates,
    parts,
    vehicles: vehicles.map((v) => {
      const reason = blocked.get(v.id) ?? busyJob.get(v.id) ?? booked.get(v.id) ?? null;
      return { id: v.id, registrationNumber: v.registrationNumber, name: v.name, available: reason == null, reason };
    }),
  };
}

/** Select one free truck for a confirmed/assigned job; reserves the appointment's slots too. */
export async function selectVehicleForJob(req: Request, jobId: string, vehicleId: string) {
  await assertJobAccess(req.user!, jobId);
  return prisma.$transaction(async (tx) => {
    const job = await tx.movingJob.findUnique({ where: { id: jobId } });
    if (!job) throw NotFound('Job');
    if (job.vehicleId) throw Conflict('ALREADY_HAS_VEHICLE', 'This job already has a truck');
    if (!['CONFIRMED', 'ASSIGNED'].includes(job.status)) throw Conflict('INVALID_STATE', `Cannot choose a truck for a ${job.status} job`);
    const { vehicles, dates, parts } = await vehicleAvailability(tx, jobId);
    const chosen = vehicles.find((v) => v.id === vehicleId);
    if (!chosen) throw NotFound('Vehicle');
    if (!chosen.available) throw Conflict('VEHICLE_UNAVAILABLE', `${chosen.registrationNumber} is not free: ${chosen.reason}`);
    const updated = await tx.movingJob.update({ where: { id: jobId }, data: { vehicleId, version: { increment: 1 } } });
    if (job.appointmentId) {
      const hasSlots = await tx.vehicleSlotBooking.count({ where: { appointmentId: job.appointmentId, releasedAt: null } });
      if (!hasSlots) {
        await reserveSlots(tx, req, { appointmentId: job.appointmentId, vehicleId, dates, parts: parts as never[] });
      }
      await tx.appointment.update({ where: { id: job.appointmentId }, data: { plannedVehicleId: vehicleId } });
    }
    await audit(tx, req, 'UPDATE', 'moving_job', jobId, { vehicleId: null }, { vehicleId });
    return updated;
  });
}
