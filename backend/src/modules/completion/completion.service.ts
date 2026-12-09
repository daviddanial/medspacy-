import type { Request } from 'express';
import { prisma, type Tx } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { AppError, Conflict, NotFound } from '../../lib/errors.js';
import { pinProblems } from '../../lib/location-pin.js';
import { assertJobAccess, can } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { notify } from '../notifications/notification.service.js';
import { evaluateEvidence, confirmationProblem, methodsWithoutNote, type ConfirmInput, type EvidenceFlag } from './completion-evidence.js';

// Fix 09: the driver can finish from ANY started step (owner: "the driver has no option to say he
// finished"). Finishing before "Arrived at destination" adds the STEPS_SKIPPED flag for the dispatcher.
const FIELD_FINISH_FROM = ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING'] as const;
const NORMAL_FINISH_FROM = ['ARRIVED_AT_DESTINATION', 'UNLOADING'];

export interface SubmitCompletionInput {
  operationId: string;
  occurredAt: string;
  pin: { lat: number; lng: number; source: 'GPS_CONFIRMED' | 'MANUAL_ADJUSTED' };
  gpsFix?: { lat: number; lng: number; accuracyM: number; recordedAt: string; isMock?: boolean } | null;
  recipientName?: string;
  note?: string;
  photoKeys?: string[];
}

/** Step 1 — driver/supervisor: "I finished". Idempotent on operationId (offline replays). */
export async function submitCompletion(req: Request, jobId: string, input: SubmitCompletionInput) {
  const user = req.user!;
  await assertJobAccess(user, jobId);
  if (!can(user, P.JOBS_COMPLETE_SUBMIT)) throw new AppError(403, 'FORBIDDEN', 'Not allowed to submit completion');
  const problems = pinProblems(input.pin.lat, input.pin.lng);
  if (problems.length) throw new AppError(422, 'INVALID_PIN', `Completion pin rejected: ${problems.join(', ')}`);

  return prisma.$transaction(async (tx) => {
    const existing = await tx.jobCompletion.findUnique({ where: { operationId: input.operationId } });
    if (existing) return { completion: existing, replayed: true };

    const job = await tx.movingJob.findUnique({ where: { id: jobId } });
    if (!job) throw NotFound('Job');
    if (job.status === 'CANCELLED') throw Conflict('JOB_CANCELLED', 'This job was cancelled by the office');
    if (job.status === 'PENDING_APPROVAL' || job.status === 'COMPLETED') throw Conflict('ALREADY_SUBMITTED', 'Completion was already submitted for this job');
    // Packing-only / labour-only jobs finish at the pickup address.
    const allowedFrom: readonly string[] = ['PACKING_ONLY', 'LABOR_ONLY'].includes(job.serviceType) ? [...FIELD_FINISH_FROM, 'ARRIVED_AT_PICKUP', 'PACKING'] : FIELD_FINISH_FROM;
    if (!allowedFrom.includes(job.status)) {
      throw Conflict('NOT_AT_DESTINATION', `Mark "Arrived at destination" first (current status: ${job.status})`, { status: job.status });
    }

    const now = new Date();
    const occurred = new Date(input.occurredAt);
    const submittedAt = occurred.getTime() > now.getTime() + 10 * 60_000 ? now : occurred;
    const destId = ['PACKING_ONLY', 'LABOR_ONLY'].includes(job.serviceType) ? job.pickupLocationId : job.destinationLocationId;
    const dest = await tx.location.findUnique({ where: { id: destId } });
    const evidence = evaluateEvidence({
      pin: input.pin,
      pinSource: input.pin.source,
      gpsFix: input.gpsFix ? { ...input.gpsFix, recordedAt: new Date(input.gpsFix.recordedAt) } : null,
      destination: dest?.latitude != null && dest.longitude != null ? { lat: Number(dest.latitude), lng: Number(dest.longitude), radiusM: dest.geofenceRadiusM } : null,
      submittedAt,
    });
    const finishFrom = ['PACKING_ONLY', 'LABOR_ONLY'].includes(job.serviceType) ? [...NORMAL_FINISH_FROM, 'ARRIVED_AT_PICKUP', 'PACKING'] : NORMAL_FINISH_FROM;
    if (!finishFrom.includes(job.status)) evidence.flags.push('STEPS_SKIPPED');

    const completion = await tx.jobCompletion.create({
      data: {
        jobId, submittedById: user.id, submittedAt, operationId: input.operationId,
        pinLat: input.pin.lat, pinLng: input.pin.lng, pinSource: input.pin.source,
        gpsLat: input.gpsFix?.lat, gpsLng: input.gpsFix?.lng, gpsAccuracyM: input.gpsFix?.accuracyM,
        gpsRecordedAt: input.gpsFix ? new Date(input.gpsFix.recordedAt) : null, gpsIsMock: input.gpsFix?.isMock ?? false,
        distanceToDestinationM: evidence.distanceToDestinationM, pinToGpsM: evidence.pinToGpsM, flags: evidence.flags,
        recipientName: input.recipientName, note: input.note, photoKeys: input.photoKeys ?? [],
      },
    });
    await tx.movingJob.update({
      where: { id: jobId },
      data: {
        status: 'PENDING_APPROVAL', version: { increment: 1 }, completedAt: submittedAt, completedById: user.id,
        completionLat: input.pin.lat, completionLng: input.pin.lng, completionNotes: input.note, customerConfirmedName: input.recipientName,
      },
    });
    await tx.jobStatusHistory.create({
      data: { jobId, fromStatus: job.status, toStatus: 'PENDING_APPROVAL', changedById: user.id, occurredAt: submittedAt, latitude: input.pin.lat, longitude: input.pin.lng, note: `Completion submitted${evidence.flags.length ? ` — flags: ${evidence.flags.join(', ')}` : ''}`, operationId: input.operationId },
    });
    await notifyApprovers(tx, job.number, jobId);
    await audit(tx, req, 'COMPLETION_SUBMITTED', 'moving_job', jobId, { status: job.status }, { completionId: completion.id, flags: evidence.flags });
    return { completion, evidence, replayed: false };
  });
}

/** Step 2 — dispatcher/admin confirms, stating HOW it was verified. */
export async function confirmCompletion(req: Request, jobId: string, input: ConfirmInput) {
  const user = req.user!;
  if (!can(user, P.JOBS_COMPLETE_APPROVE)) throw new AppError(403, 'FORBIDDEN', 'Only dispatchers/admins can confirm completion');
  return prisma.$transaction(async (tx) => {
    const done = await tx.jobStatusHistory.findUnique({ where: { operationId: input.operationId } });
    if (done) return { job: await tx.movingJob.findUniqueOrThrow({ where: { id: jobId } }), replayed: true };
    const job = await tx.movingJob.findUnique({ where: { id: jobId } });
    if (!job) throw NotFound('Job');
    if (job.status !== 'PENDING_APPROVAL') throw Conflict('NOT_AWAITING_CONFIRMATION', `Job is ${job.status}`);
    const c = await tx.jobCompletion.findFirst({ where: { jobId, status: 'PENDING' }, orderBy: { createdAt: 'desc' } });
    if (!c) throw Conflict('NO_SUBMISSION', 'No pending completion submission');
    if (c.submittedById === user.id && user.role !== 'ADMIN') throw new AppError(403, 'FORBIDDEN', 'You cannot confirm your own completion');

    const evidence = { flags: c.flags as EvidenceFlag[], distanceToDestinationM: c.distanceToDestinationM, pinToGpsM: c.pinToGpsM, methodsWithoutNote: methodsWithoutNote(c.flags) };
    const problem = confirmationProblem(evidence, input, c.photoKeys.length > 0);
    if (problem) throw new AppError(422, 'CONFIRMATION_REJECTED', problem, { flags: c.flags });

    const now = new Date();
    await tx.jobCompletion.update({ where: { id: c.id }, data: { status: 'CONFIRMED', reviewedById: user.id, reviewedAt: now, confirmationMethod: input.method, reviewNotes: input.notes, calledNumber: input.calledNumber } });
    // completedAt stays = driver's submission time (drives colours & P&L month).
    const updated = await tx.movingJob.update({ where: { id: jobId }, data: { status: 'COMPLETED', completionApprovedById: user.id, completionApprovedAt: now, version: { increment: 1 } } });
    await tx.jobStatusHistory.create({ data: { jobId, fromStatus: 'PENDING_APPROVAL', toStatus: 'COMPLETED', changedById: user.id, occurredAt: now, note: `Confirmed by ${input.method}${input.notes ? `: ${input.notes}` : ''}`, operationId: input.operationId } });

    if (updated.vehicleId) {
      const busy = await tx.movingJob.count({ where: { vehicleId: updated.vehicleId, id: { not: jobId }, status: { in: ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING'] } } });
      if (!busy) await tx.vehicle.update({ where: { id: updated.vehicleId }, data: { status: 'AVAILABLE' } });
    }
    await tx.gpsTrackingSession.updateMany({ where: { jobId, status: 'ACTIVE' }, data: { status: 'ENDED', endedAt: now, endReason: 'JOB_COMPLETED' } });
    if (updated.appointmentId) await tx.appointment.update({ where: { id: updated.appointmentId }, data: { status: 'COMPLETED' } });
    await notify(tx, c.submittedById, 'JOB_COMPLETED', { jobId, jobNumber: updated.number });
    await audit(tx, req, 'COMPLETION_CONFIRMED', 'moving_job', jobId, { status: 'PENDING_APPROVAL' }, { status: 'COMPLETED', method: input.method, notes: input.notes });
    return { job: updated, replayed: false };
  });
}

/** Dispatcher rejects: job goes back to UNLOADING and the driver is told why. */
export async function rejectCompletion(req: Request, jobId: string, reason: string, operationId: string) {
  const user = req.user!;
  if (!can(user, P.JOBS_COMPLETE_APPROVE)) throw new AppError(403, 'FORBIDDEN', 'Only dispatchers/admins can reject completion');
  return prisma.$transaction(async (tx) => {
    const job = await tx.movingJob.findUnique({ where: { id: jobId } });
    if (!job) throw NotFound('Job');
    if (job.status !== 'PENDING_APPROVAL') throw Conflict('NOT_AWAITING_CONFIRMATION', `Job is ${job.status}`);
    const c = await tx.jobCompletion.findFirst({ where: { jobId, status: 'PENDING' }, orderBy: { createdAt: 'desc' } });
    if (c) await tx.jobCompletion.update({ where: { id: c.id }, data: { status: 'REJECTED', reviewedById: user.id, reviewedAt: new Date(), reviewNotes: reason } });
    const updated = await tx.movingJob.update({ where: { id: jobId }, data: { status: 'UNLOADING', completedAt: null, completedById: null, version: { increment: 1 } } });
    await tx.jobStatusHistory.create({ data: { jobId, fromStatus: 'PENDING_APPROVAL', toStatus: 'UNLOADING', changedById: user.id, occurredAt: new Date(), note: `Completion rejected: ${reason}`, operationId } });
    if (c) await notify(tx, c.submittedById, 'JOB_COMPLETION_PENDING', { jobId, jobNumber: job.number });
    await audit(tx, req, 'COMPLETION_REJECTED', 'moving_job', jobId, null, { reason });
    return updated;
  });
}

/** Review queue for dispatchers: everything awaiting confirmation, oldest first, with evidence. */
export async function reviewQueue() {
  const jobs = await prisma.movingJob.findMany({
    where: { status: 'PENDING_APPROVAL', deletedAt: null },
    orderBy: { completedAt: 'asc' },
    include: {
      customer: { select: { fullName: true, primaryPhone: true } },
      assignments: { where: { role: 'DRIVER' }, include: { employee: { select: { fullName: true, phone: true } } } },
      completions: { where: { status: 'PENDING' }, orderBy: { createdAt: 'desc' }, take: 1 },
    },
  });
  const destIds = jobs.map((j) => j.destinationLocationId);
  const dests = new Map((await prisma.location.findMany({ where: { id: { in: destIds } } })).map((l) => [l.id, l]));
  return jobs.map((j) => ({
    jobId: j.id, number: j.number, customer: j.customer, driver: j.assignments[0]?.employee ?? null,
    destination: dests.get(j.destinationLocationId) ?? null, completion: j.completions[0] ?? null,
    waitingMinutes: j.completedAt ? Math.round((Date.now() - j.completedAt.getTime()) / 60000) : null,
  }));
}

async function notifyApprovers(tx: Tx, jobNumber: string, jobId: string) {
  const approvers = await tx.user.findMany({
    where: { status: 'ACTIVE', role: { permissions: { some: { permission: { code: P.JOBS_COMPLETE_APPROVE } } } } },
    select: { id: true },
  });
  for (const a of approvers) await notify(tx, a.id, 'JOB_COMPLETION_PENDING', { jobId, jobNumber });
}
