/**
 * Fix 08 (C) — "share live location" like Telegram: one link, anyone with it follows the truck on a
 * map until the share expires, is stopped, or (untilJobEnds) the job is completed/cancelled.
 * Tokens: 32 random bytes (base64url) shown ONCE; only SHA-256 is stored.
 */
import { createHash, randomBytes } from 'node:crypto';
import type { Request } from 'express';
import { prisma } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { AppError, NotFound } from '../../lib/errors.js';
import { assertJobAccess, can } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { getSetting } from '../settings/settings.service.js';

export const hashToken = (t: string) => createHash('sha256').update(t).digest('hex');
const MIN = 60_000;

/** Pure: when does a share end? (unit-tested) */
export function shareExpiry(now: Date, opts: { minutes?: number; untilJobEnds?: boolean; jobScheduledEnd?: Date | null }): Date {
  if (opts.untilJobEnds && opts.jobScheduledEnd) {
    // until the job ends, but never more than 24 h and at least 1 h from now
    const end = Math.max(opts.jobScheduledEnd.getTime() + 6 * 60 * MIN, now.getTime() + 60 * MIN);
    return new Date(Math.min(end, now.getTime() + 24 * 60 * MIN));
  }
  const m = Math.min(Math.max(opts.minutes ?? 60, 15), 24 * 60);
  return new Date(now.getTime() + m * MIN);
}

export async function createShare(req: Request, input: { vehicleId?: string; jobId?: string; minutes?: number; untilJobEnds?: boolean }) {
  const u = req.user!;
  let vehicleId = input.vehicleId ?? null;
  let job: { id: string; vehicleId: string | null; scheduledEnd: Date; status: string } | null = null;
  if (input.jobId) {
    if (!can(u, P.GPS_LIVE_READ)) await assertJobAccess(u, input.jobId); // a driver shares only own job
    job = await prisma.movingJob.findUnique({ where: { id: input.jobId }, select: { id: true, vehicleId: true, scheduledEnd: true, status: true } });
    if (!job) throw NotFound('Job');
    if (['COMPLETED', 'CANCELLED'].includes(job.status)) throw new AppError(409, 'JOB_CLOSED', 'This job is already closed');
    vehicleId = vehicleId ?? job.vehicleId;
  } else if (!can(u, P.GPS_LIVE_READ)) {
    throw new AppError(403, 'FORBIDDEN', 'Only the office can share a truck without a job');
  }
  if (!vehicleId) throw new AppError(422, 'NO_VEHICLE', 'This job has no truck yet');
  const token = randomBytes(32).toString('base64url');
  const expiresAt = shareExpiry(new Date(), { minutes: input.minutes, untilJobEnds: input.untilJobEnds && !!job, jobScheduledEnd: job?.scheduledEnd });
  const share = await prisma.$transaction(async (tx) => {
    const s = await tx.liveShare.create({ data: { tokenHash: hashToken(token), vehicleId: vehicleId!, jobId: job?.id, untilJobEnds: !!(input.untilJobEnds && job), expiresAt, createdById: u.id } });
    await audit(tx, req, 'LIVE_SHARE_CREATE', 'vehicle', vehicleId, null, { shareId: s.id, jobId: job?.id, expiresAt });
    return s;
  });
  const base = (process.env.PUBLIC_BASE_URL ?? '').replace(/\/$/, '');
  return { id: share.id, token, url: `${base}/t/${token}`, expiresAt: share.expiresAt };
}

export async function activeShares() {
  const rows = await prisma.liveShare.findMany({ where: { revokedAt: null, expiresAt: { gt: new Date() } }, orderBy: { createdAt: 'desc' }, take: 100 });
  const vehicles = new Map((await prisma.vehicle.findMany({ where: { id: { in: rows.map((r) => r.vehicleId) } }, select: { id: true, name: true, registrationNumber: true } })).map((v) => [v.id, v]));
  return rows.map((r) => ({ id: r.id, vehicle: vehicles.get(r.vehicleId) ?? null, jobId: r.jobId, untilJobEnds: r.untilJobEnds, expiresAt: r.expiresAt, viewCount: r.viewCount, lastViewedAt: r.lastViewedAt }));
}

export async function revokeShare(req: Request, id: string) {
  const s = await prisma.liveShare.findUnique({ where: { id } });
  if (!s) throw NotFound('Live share');
  if (s.createdById !== req.user!.id && !can(req.user!, P.GPS_LIVE_READ)) throw new AppError(403, 'FORBIDDEN', 'Not your share');
  await prisma.$transaction(async (tx) => {
    await tx.liveShare.update({ where: { id }, data: { revokedAt: new Date() } });
    await audit(tx, req, 'LIVE_SHARE_REVOKE', 'vehicle', s.vehicleId, null, { shareId: id });
  });
}

/** What the public page shows. Truck + job number + position + short trail. No customer data. */
export async function publicView(token: string) {
  const s = await prisma.liveShare.findUnique({ where: { tokenHash: hashToken(token) } });
  if (!s) throw NotFound('Live location');
  const job = s.jobId ? await prisma.movingJob.findUnique({ where: { id: s.jobId }, select: { number: true, status: true } }) : null;
  const ended = !!s.revokedAt || s.expiresAt <= new Date() || (s.untilJobEnds && !!job && ['COMPLETED', 'CANCELLED'].includes(job.status));
  const company = await getSetting<string>('company.name', '');
  if (ended) return { ended: true, company, expiresAt: s.expiresAt };
  const v = await prisma.vehicle.findUniqueOrThrow({ where: { id: s.vehicleId }, select: { name: true, registrationNumber: true, lastLatitude: true, lastLongitude: true, lastLocationAt: true } });
  const trail = await prisma.$queryRaw<{ lat: string; lng: string; at: Date; speed: string | null; heading: string | null }[]>`
    SELECT latitude::text AS lat, longitude::text AS lng, recorded_at AS at, speed_kmh::text AS speed, heading::text AS heading FROM gps_locations
    WHERE vehicle_id = ${s.vehicleId}::uuid AND recorded_at >= ${new Date(Date.now() - 30 * MIN)} AND NOT is_mock ORDER BY recorded_at DESC LIMIT 120`;
  const offlineSec = await getSetting<number>('gps.offline_threshold_seconds', 900);
  await prisma.liveShare.update({ where: { id: s.id }, data: { viewCount: { increment: 1 }, lastViewedAt: new Date() } });
  const last = trail[0];
  const pos = last ? { lat: Number(last.lat), lng: Number(last.lng), at: last.at, speedKmh: last.speed ? Number(last.speed) : null, heading: last.heading ? Number(last.heading) : null }
    : v.lastLatitude && v.lastLongitude && v.lastLocationAt ? { lat: Number(v.lastLatitude), lng: Number(v.lastLongitude), at: v.lastLocationAt, speedKmh: null, heading: null } : null;
  return {
    ended: false, company, expiresAt: s.expiresAt,
    vehicle: { name: v.name, registration: v.registrationNumber }, job: job ? { number: job.number, status: job.status } : null,
    position: pos, stale: !pos || Date.now() - new Date(pos.at).getTime() > offlineSec * 1000,
    trail: trail.reverse().map((p) => [Number(p.lat), Number(p.lng)]),
  };
}
