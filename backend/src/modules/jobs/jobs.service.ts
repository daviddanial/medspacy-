import type { Request } from 'express';
import { prisma, financialTx, type Tx } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { AppError, BadRequest, Conflict, NotFound } from '../../lib/errors.js';
import { can, assertJobAccess } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import type { AuthUser } from '../../middleware/auth.js';
import { notify } from '../notifications/notification.service.js';
import {
  canTransition, flowRank, requiredActor, STATUS_TIMESTAMP,
  type JobStatus, type ServiceType,
} from './job-state-machine.js';

/** Convert an appointment into a job, preserving customer, schedule, price and advance payments. */
export async function convertAppointment(req: Request, appointmentId: string, input: { serviceType?: ServiceType; description?: string }) {
  return financialTx((tx) => convertAppointmentTx(tx, req, appointmentId, input));
}

/** Same conversion inside an existing transaction (Fix 13 driver offers). */
export async function convertAppointmentTx(tx: Tx, req: Request, appointmentId: string, input: { serviceType?: ServiceType; description?: string } = {}) {
    const appt = await tx.appointment.findUnique({ where: { id: appointmentId } });
    if (!appt || appt.deletedAt) throw NotFound('Appointment');
    if (!['PENDING', 'CONFIRMED', 'RESCHEDULED'].includes(appt.status)) {
      throw Conflict('INVALID_APPOINTMENT_STATE', `Appointment is ${appt.status}`);
    }
    const job = await tx.movingJob.create({
      data: {
        customerId: appt.customerId,
        appointmentId: appt.id,
        serviceType: input.serviceType ?? 'LOCAL_MOVE',
        scheduledStart: appt.scheduledStart,
        scheduledEnd: appt.scheduledEnd,
        pickupLocationId: appt.pickupLocationId,
        destinationLocationId: appt.destinationLocationId,
        agreedPrice: appt.estimatedPrice,
        vehicleId: appt.plannedVehicleId,
        description: input.description,
        notes: appt.notes,
        status: 'CONFIRMED',
        createdById: req.user!.id,
      },
    });
    // Fix 03: the vehicle slots held by the appointment now belong to the job too.
    await tx.vehicleSlotBooking.updateMany({ where: { appointmentId: appt.id, releasedAt: null }, data: { jobId: job.id } });
    // Advance payments taken on the appointment now belong to the job (linkage only, amount untouched).
    await tx.payment.updateMany({ where: { appointmentId: appt.id, jobId: null }, data: { jobId: job.id } });
    await tx.appointment.update({ where: { id: appt.id }, data: { status: 'CONVERTED_TO_JOB' } });
    await tx.jobStatusHistory.create({ data: { jobId: job.id, toStatus: 'CONFIRMED', changedById: req.user!.id, occurredAt: new Date(), note: `Converted from ${appt.number}` } });

    const crew: { employeeId: string; role: 'SUPERVISOR' | 'DRIVER' }[] = [];
    if (appt.plannedSupervisorId) crew.push({ employeeId: appt.plannedSupervisorId, role: 'SUPERVISOR' });
    if (appt.plannedDriverId) crew.push({ employeeId: appt.plannedDriverId, role: 'DRIVER' });
    if (crew.length) await assignCrewTx(tx, req, job.id, crew);

    await audit(tx, req, 'CREATE', 'moving_job', job.id, null, job);
    return job;
}

/**
 * Assign crew. Overlaps are rejected by the EXCLUDE constraint (excl_employee_overlap);
 * we also pre-check to return a precise, translated message listing the conflicting job.
 */
export async function assignCrewTx(tx: Tx, req: Request, jobId: string, crew: { employeeId: string; role: 'SUPERVISOR' | 'DRIVER' | 'PACKER' | 'LABORER' | 'HELPER' }[]) {
  const job = await tx.movingJob.findUniqueOrThrow({ where: { id: jobId } });
  if (['COMPLETED', 'CANCELLED'].includes(job.status)) throw Conflict('JOB_CLOSED', 'Cannot assign crew to a closed job');

  for (const c of crew) {
    const emp = await tx.employee.findUnique({ where: { id: c.employeeId } });
    if (!emp || !emp.isActive || emp.deletedAt) throw BadRequest('EMPLOYEE_INACTIVE', 'Employee is not active');
    const clash = await tx.jobAssignment.findFirst({
      where: {
        employeeId: c.employeeId, jobId: { not: jobId }, status: { notIn: ['DECLINED', 'REMOVED'] },
        windowStart: { lt: job.scheduledEnd }, windowEnd: { gt: job.scheduledStart },
      },
      include: { job: { select: { number: true } } },
    });
    if (clash) throw Conflict('EMPLOYEE_SCHEDULE_CONFLICT', `${emp.fullName} is already on ${clash.job.number} at that time`, { jobNumber: clash.job.number });

    await tx.jobAssignment.upsert({
      where: { jobId_employeeId: { jobId, employeeId: c.employeeId } },
      create: { jobId, employeeId: c.employeeId, role: c.role, windowStart: job.scheduledStart, windowEnd: job.scheduledEnd, assignedById: req.user!.id },
      update: { role: c.role, status: 'ASSIGNED' },
    });
    if (emp.userId) await notify(tx, emp.userId, 'JOB_ASSIGNED', { jobId, jobNumber: job.number });
  }
  const hasDriver = await tx.jobAssignment.count({ where: { jobId, role: 'DRIVER', status: { notIn: ['DECLINED', 'REMOVED'] } } });
  if (hasDriver && job.vehicleId && job.status === 'CONFIRMED') {
    await tx.movingJob.update({ where: { id: jobId }, data: { status: 'ASSIGNED', version: { increment: 1 } } });
    await tx.jobStatusHistory.create({ data: { jobId, fromStatus: 'CONFIRMED', toStatus: 'ASSIGNED', changedById: req.user!.id, occurredAt: new Date() } });
  }
}

export async function assignVehicle(req: Request, jobId: string, vehicleId: string) {
  return prisma.$transaction(async (tx) => {
    const v = await tx.vehicle.findUnique({ where: { id: vehicleId } });
    if (!v || !v.isActive || v.deletedAt) throw NotFound('Vehicle');
    if (v.status === 'UNDER_MAINTENANCE' || v.status === 'INACTIVE') {
      throw Conflict('VEHICLE_UNAVAILABLE', `Vehicle ${v.registrationNumber} is ${v.status}`);
    }
    // Time-overlap check is enforced by excl_vehicle_overlap.
    const job = await tx.movingJob.update({ where: { id: jobId }, data: { vehicleId, version: { increment: 1 } } });
    await audit(tx, req, 'UPDATE', 'moving_job', jobId, null, { vehicleId });
    return job;
  });
}

export interface StatusUpdateInput {
  toStatus: JobStatus;
  occurredAt: string; // device time (offline-safe)
  operationId: string; // uuid generated on device
  latitude?: number;
  longitude?: number;
  note?: string;
  expectedVersion?: number;
}

/**
 * Server-authoritative status update with offline replay semantics:
 *  - same operationId again        -> returns current job (idempotent)
 *  - job already past target step  -> accepted as no-op ("stale but harmless")
 *  - job cancelled meanwhile       -> 409 JOB_CANCELLED (client shows conflict banner)
 */
export async function updateStatus(req: Request, jobId: string, input: StatusUpdateInput) {
  const user = req.user as AuthUser;
  await assertJobAccess(user, jobId);

  return prisma.$transaction(async (tx) => {
    const dup = await tx.jobStatusHistory.findUnique({ where: { operationId: input.operationId } });
    const job = await tx.movingJob.findUnique({ where: { id: jobId } });
    if (!job) throw NotFound('Job');
    if (dup) return { job, replayed: true };

    const to = input.toStatus;
    const from = job.status as JobStatus;
    if (from === 'CANCELLED') throw Conflict('JOB_CANCELLED', 'This job was cancelled by the office');
    // Fix 01: finishing a job needs a map pin + evidence, and confirming needs a method.
    // Both go through /jobs/:id/completion[/confirm], never through the plain status endpoint.
    if (to === 'PENDING_APPROVAL' || to === 'COMPLETED') {
      throw Conflict('USE_COMPLETION_ENDPOINT', 'Use "Finish job" (driver) or "Confirm completion" (dispatcher)');
    }

    // Field crew asking for COMPLETED get PENDING_APPROVAL if approval is required.
    const isApprover = can(user, P.JOBS_COMPLETE_APPROVE);
    const isOffice = can(user, P.JOBS_WRITE);

    // Field crew never move a job backwards. A target at/behind the current step is an
    // offline replay (or a re-submitted completion) => harmless no-op, NOT a "send back".
    if (!isApprover && !isOffice && to !== 'CANCELLED' && flowRank(to) <= flowRank(from)) {
      return { job, replayed: true, stale: true };
    }

    // Sending a job back from "awaiting confirmation" is a rejection with a reason (completion endpoint).
    if (from === 'PENDING_APPROVAL' && to === 'UNLOADING') throw Conflict('USE_COMPLETION_ENDPOINT', 'Use "Reject completion" and give a reason');

    // Fix 10 — capacity is by truck, not by crew. No truck, no start.
    if (to === 'TEAM_EN_ROUTE' && !job.vehicleId) {
      throw Conflict('VEHICLE_REQUIRED', 'Choose a truck for this job before starting');
    }

    if (!canTransition(from, to, job.serviceType as ServiceType)) {
      if (flowRank(from) >= flowRank(to) && to !== 'CANCELLED') return { job, replayed: true, stale: true };
      throw Conflict('INVALID_TRANSITION', `Cannot move job from ${from} to ${to}`, { from, to });
    }

    const actor = requiredActor(from, to);
    if (actor === 'OFFICE' && !can(user, P.JOBS_WRITE)) throw new AppError(403, 'FORBIDDEN', 'Office permission required');
    if (actor === 'APPROVER' && !isApprover) throw new AppError(403, 'FORBIDDEN', 'Approval permission required');
    if (actor === 'FIELD' && !can(user, P.JOBS_STATUS_UPDATE)) throw new AppError(403, 'FORBIDDEN', 'Not allowed');

    const occurredAt = new Date(input.occurredAt);
    const now = new Date();
    // Reject device clocks that are wildly off (> 10 min in the future).
    const effectiveAt = occurredAt.getTime() > now.getTime() + 10 * 60_000 ? now : occurredAt;

    // Completion (PENDING_APPROVAL / COMPLETED) is handled by completion.service.ts (Fix 01).
    const data: Record<string, unknown> = { status: to, version: { increment: 1 } };
    const tsField = STATUS_TIMESTAMP[to];
    if (tsField) data[tsField] = effectiveAt;

    const updated = await tx.movingJob.update({ where: { id: jobId }, data });
    await tx.jobStatusHistory.create({
      data: {
        jobId, fromStatus: from, toStatus: to, changedById: user.id, occurredAt: effectiveAt,
        latitude: input.latitude, longitude: input.longitude, note: input.note, operationId: input.operationId,
      },
    });

    // Side effects
    if (to === 'TEAM_EN_ROUTE' && updated.vehicleId) {
      await tx.vehicle.update({ where: { id: updated.vehicleId }, data: { status: 'ON_JOB' } });
      await notifyAdmins(tx, 'JOB_STARTED', { jobId, jobNumber: updated.number });
    }
    if (to === 'ARRIVED_AT_PICKUP') await notifyAdmins(tx, 'ARRIVED_AT_PICKUP', { jobId, jobNumber: updated.number });
    if (to === 'CANCELLED') {
      if (updated.vehicleId) {
        const stillBusy = await tx.movingJob.count({
          where: { vehicleId: updated.vehicleId, id: { not: jobId }, status: { in: ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING'] } },
        });
        if (!stillBusy) await tx.vehicle.update({ where: { id: updated.vehicleId }, data: { status: 'AVAILABLE' } });
      }
      await tx.gpsTrackingSession.updateMany({ where: { jobId, status: 'ACTIVE' }, data: { status: 'ENDED', endedAt: now, endReason: 'JOB_CANCELLED' } });
      // Fix 03: a cancelled job frees its vehicle slots on the booking calendar.
      await tx.vehicleSlotBooking.updateMany({ where: { jobId, releasedAt: null }, data: { releasedAt: now, releaseReason: 'CANCELLED' } });
    }
    await audit(tx, req, 'STATUS_CHANGE', 'moving_job', jobId, { status: from }, { status: to });
    return { job: updated, replayed: false };
  });
}

async function notifyAdmins(tx: Tx, type: Parameters<typeof notify>[2], payload: Record<string, string>) {
  const admins = await tx.user.findMany({ where: { role: { code: 'ADMIN' }, status: 'ACTIVE' }, select: { id: true } });
  for (const a of admins) await notify(tx, a.id, type, payload);
}
