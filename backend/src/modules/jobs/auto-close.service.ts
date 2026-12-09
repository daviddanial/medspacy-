/**
 * Fix 08 (B) — the owner's rule for days that have passed:
 *   • not started (appointment not converted, or job BOOKED / CONFIRMED / ASSIGNED)  → CANCEL
 *   • started (TEAM_EN_ROUTE … UNLOADING) but not finished                       → mark COMPLETED
 *   • driver said "finished" (PENDING_APPROVAL) but nobody confirmed                → CONFIRM (completed)
 * "Passed" = the Addis-local day of the scheduled end is over (+ optional grace hours).
 * Every action is marked auto_* (shown on cards and in a review list), audited as SYSTEM, notified
 * to admins/dispatchers, and runs idempotently (guarded on the status it expects).
 */
import { prisma, type Tx } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { getSetting } from '../settings/settings.service.js';
import { notify } from '../notifications/notification.service.js';
import { P } from '../../middleware/permissions.js';

const H = 3600_000, DAY = 24 * H, ADDIS = 3 * H;
export const NOT_STARTED = ['BOOKED', 'CONFIRMED', 'ASSIGNED'] as const;
export const STARTED = ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING'] as const;
export const OPEN_APPOINTMENT = ['PENDING', 'CONFIRMED', 'RESCHEDULED'] as const;
export type AutoAction = 'CANCEL' | 'COMPLETE' | 'CONFIRM';

/** First instant at which the last service day counts as "passed" (Addis midnight after it + grace). */
export function closesAt(scheduledEnd: Date, graceHours = 0): Date {
  const lastDayStartLocal = Math.floor((scheduledEnd.getTime() - 1 + ADDIS) / DAY) * DAY; // local midnight of the last day
  return new Date(lastDayStartLocal + DAY - ADDIS + graceHours * H);
}

/** Pure decision (unit-tested). */
export function autoCloseAction(e: { kind: 'APPOINTMENT' | 'JOB'; status: string; scheduledEnd: Date }, now: Date, graceHours = 0): AutoAction | null {
  if (now < closesAt(e.scheduledEnd, graceHours)) return null;
  if (e.kind === 'APPOINTMENT') return (OPEN_APPOINTMENT as readonly string[]).includes(e.status) ? 'CANCEL' : null;
  if ((NOT_STARTED as readonly string[]).includes(e.status)) return 'CANCEL';
  if ((STARTED as readonly string[]).includes(e.status)) return 'COMPLETE';
  if (e.status === 'PENDING_APPROVAL') return 'CONFIRM';
  return null;
}

/** The SYSTEM actor for history rows (cannot log in: status DEACTIVATED, unusable password). */
let systemUserId: string | null = null;
export async function systemUser(): Promise<string> {
  if (systemUserId) return systemUserId;
  const role = await prisma.role.findUniqueOrThrow({ where: { code: 'ADMIN' } });
  const u = await prisma.user.upsert({
    where: { username: '__system__' }, update: {},
    create: { username: '__system__', passwordHash: '!disabled', status: 'DEACTIVATED', roleId: role.id, mustChangePassword: false },
  });
  systemUserId = u.id;
  return u.id;
}

async function tellOffice(tx: Tx, number: string, what: string) {
  const users = await tx.user.findMany({
    where: { status: 'ACTIVE', role: { permissions: { some: { permission: { code: { in: [P.JOBS_COMPLETE_APPROVE, P.DASHBOARD_FINANCE] } } } } } }, select: { id: true },
  });
  for (const u of users) await notify(tx, u.id, 'AUTO_CLOSED', { number, what });
}

const freeVehicle = async (tx: Tx, vehicleId: string | null, jobId: string) => {
  if (!vehicleId) return;
  const busy = await tx.movingJob.count({ where: { vehicleId, id: { not: jobId }, status: { in: [...STARTED] } } });
  if (!busy) await tx.vehicle.update({ where: { id: vehicleId }, data: { status: 'AVAILABLE' } });
};

export interface AutoCloseResult { cancelledAppointments: string[]; cancelledJobs: string[]; completedJobs: string[]; confirmedJobs: string[] }

export async function runAutoClose(now = new Date()): Promise<AutoCloseResult> {
  const out: AutoCloseResult = { cancelledAppointments: [], cancelledJobs: [], completedJobs: [], confirmedJobs: [] };
  if (!(await getSetting<boolean>('jobs.auto_close_enabled', true))) return out;
  const grace = await getSetting<number>('jobs.auto_close_grace_hours', 0);
  const actor = await systemUser();
  const sys = { user: { id: actor, role: 'SYSTEM' }, ip: undefined, headers: {}, requestId: 'auto-close' } as never;
  // anything whose scheduled end is before today's Addis midnight is a candidate; closesAt() decides exactly
  const horizon = new Date(now.getTime() - grace * H);

  // 1. appointments never turned into a job
  const appts = await prisma.appointment.findMany({ where: { deletedAt: null, status: { in: [...OPEN_APPOINTMENT] }, job: null, scheduledEnd: { lt: horizon } }, take: 500 });
  for (const a of appts) {
    if (autoCloseAction({ kind: 'APPOINTMENT', status: a.status, scheduledEnd: a.scheduledEnd }, now, grace) !== 'CANCEL') continue;
    await prisma.$transaction(async (tx) => {
      const n = await tx.appointment.updateMany({ where: { id: a.id, status: a.status }, data: { status: 'CANCELLED', cancellationReason: 'Day passed — not started (closed automatically)', autoClosedAt: now, autoCloseKind: 'AUTO_CANCELLED_NOT_STARTED' } });
      if (!n.count) return;
      await tx.vehicleSlotBooking.updateMany({ where: { appointmentId: a.id, releasedAt: null }, data: { releasedAt: now, releaseReason: 'CANCELLED' } });
      await audit(tx, sys, 'AUTO_CANCEL', 'appointment', a.id, { status: a.status }, { status: 'CANCELLED', reason: 'day passed, not started' });
      await tellOffice(tx, a.number, 'cancelled, it was not started');
      out.cancelledAppointments.push(a.number);
    });
  }

  // 2. jobs
  const jobs = await prisma.movingJob.findMany({
    where: { deletedAt: null, status: { in: [...NOT_STARTED, ...STARTED, 'PENDING_APPROVAL'] }, scheduledEnd: { lt: horizon } },
    include: { statusHistory: { orderBy: { occurredAt: 'desc' }, take: 1 } }, take: 500,
  });
  for (const j of jobs) {
    const action = autoCloseAction({ kind: 'JOB', status: j.status, scheduledEnd: j.scheduledEnd }, now, grace);
    if (!action) continue;
    const dayEnd = new Date(closesAt(j.scheduledEnd).getTime() - 1);
    await prisma.$transaction(async (tx) => {
      if (action === 'CANCEL') {
        const n = await tx.movingJob.updateMany({ where: { id: j.id, status: j.status }, data: { status: 'CANCELLED', cancelledAt: now, cancellationReason: 'Day passed — not started (closed automatically)', autoClosedAt: now, autoCloseKind: 'AUTO_CANCELLED_NOT_STARTED', autoCloseFromStatus: j.status, version: { increment: 1 } } });
        if (!n.count) return;
        await tx.jobStatusHistory.create({ data: { jobId: j.id, fromStatus: j.status, toStatus: 'CANCELLED', changedById: actor, occurredAt: now, note: 'Closed automatically: the day passed and the job was not started', operationId: `auto-close:${j.id}:${now.toISOString()}` } });
        await tx.vehicleSlotBooking.updateMany({ where: { OR: [{ jobId: j.id }, ...(j.appointmentId ? [{ appointmentId: j.appointmentId }] : [])], releasedAt: null }, data: { releasedAt: now, releaseReason: 'CANCELLED' } });
        if (j.appointmentId) await tx.appointment.update({ where: { id: j.appointmentId }, data: { status: 'CANCELLED', cancellationReason: 'Job not started — day passed', autoClosedAt: now, autoCloseKind: 'AUTO_CANCELLED_NOT_STARTED' } });
        await audit(tx, sys, 'AUTO_CANCEL', 'moving_job', j.id, { status: j.status }, { status: 'CANCELLED' });
        await tellOffice(tx, j.number, 'cancelled, it was not started');
        out.cancelledJobs.push(j.number);
        return;
      }
      // COMPLETE (started, not finished) or CONFIRM (finished, not confirmed)
      const last = j.statusHistory[0]?.occurredAt ?? j.scheduledEnd;
      const completedAt = action === 'CONFIRM' && j.completedAt ? j.completedAt : new Date(Math.min(Math.max(last.getTime(), j.scheduledEnd.getTime()), dayEnd.getTime()));
      const kind = action === 'CONFIRM' ? 'AUTO_CONFIRMED_DAY_PASSED' : 'AUTO_COMPLETED_DAY_PASSED';
      const n = await tx.movingJob.updateMany({
        where: { id: j.id, status: j.status },
        data: { status: 'COMPLETED', completedAt, completionApprovedById: actor, completionApprovedAt: now, autoClosedAt: now, autoCloseKind: kind, autoCloseFromStatus: j.status, version: { increment: 1 } },
      });
      if (!n.count) return;
      if (action === 'CONFIRM') {
        await tx.jobCompletion.updateMany({ where: { jobId: j.id, status: 'PENDING' }, data: { status: 'CONFIRMED', reviewedById: actor, reviewedAt: now, confirmationMethod: 'AUTO_DAY_PASSED', reviewNotes: 'Confirmed automatically: the day passed' } });
      }
      await tx.jobStatusHistory.create({ data: { jobId: j.id, fromStatus: j.status, toStatus: 'COMPLETED', changedById: actor, occurredAt: now,
        note: action === 'CONFIRM' ? 'Confirmed automatically: the day passed' : 'Completed automatically: started but not finished when the day passed', operationId: `auto-close:${j.id}:${now.toISOString()}` } });
      await freeVehicle(tx, j.vehicleId, j.id);
      await tx.gpsTrackingSession.updateMany({ where: { jobId: j.id, status: 'ACTIVE' }, data: { status: 'ENDED', endedAt: now, endReason: 'JOB_COMPLETED' } });
      if (j.appointmentId) await tx.appointment.update({ where: { id: j.appointmentId }, data: { status: 'COMPLETED' } });
      await tx.liveShare.updateMany({ where: { jobId: j.id, untilJobEnds: true, revokedAt: null }, data: { revokedAt: now } });
      await audit(tx, sys, action === 'CONFIRM' ? 'AUTO_CONFIRM' : 'AUTO_COMPLETE', 'moving_job', j.id, { status: j.status }, { status: 'COMPLETED', completedAt });
      await tellOffice(tx, j.number, action === 'CONFIRM' ? 'confirmed as completed' : 'marked completed — it was started but not finished');
      (action === 'CONFIRM' ? out.confirmedJobs : out.completedJobs).push(j.number);
    });
  }
  return out;
}

/** For the office: what the system closed in the last N days (to check and, if needed, correct). */
export async function recentlyAutoClosed(days = 7) {
  const since = new Date(Date.now() - days * DAY);
  const [jobs, appts] = await Promise.all([
    prisma.movingJob.findMany({ where: { autoClosedAt: { gte: since } }, select: { id: true, number: true, status: true, autoCloseKind: true, autoCloseFromStatus: true, autoClosedAt: true, scheduledStart: true, customer: { select: { fullName: true } } }, orderBy: { autoClosedAt: 'desc' } }),
    prisma.appointment.findMany({ where: { autoClosedAt: { gte: since }, job: null }, select: { id: true, number: true, status: true, autoCloseKind: true, autoClosedAt: true, scheduledStart: true, customer: { select: { fullName: true } } }, orderBy: { autoClosedAt: 'desc' } }),
  ]);
  return [...jobs.map((j) => ({ kind: 'JOB', ...j, customer: j.customer.fullName })), ...appts.map((a) => ({ kind: 'APPOINTMENT', ...a, autoCloseFromStatus: null, customer: a.customer.fullName }))];
}
