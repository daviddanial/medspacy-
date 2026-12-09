import { createHash, randomBytes } from 'node:crypto';
import { Prisma, type GpsTrackingSession } from '@prisma/client';
import { prisma } from '../../lib/prisma.js';
import { AppError, Conflict, NotFound } from '../../lib/errors.js';
import { distanceM, isPlausibleJump, signalState } from '../../lib/geo.js';
import { addisDayRange } from '../../lib/business-time.js';
import type { AuthUser } from '../../middleware/auth.js';
import { getSetting } from '../settings/settings.service.js';
import { emitAlert, emitPosition } from './realtime.js';
import type { NormalizedFix } from './providers/provider.js';

export interface PhonePoint {
  clientPointId: string; // uuid generated on device; dedupes offline re-sends
  lat: number;
  lng: number;
  accuracyM?: number;
  speedKmh?: number;
  heading?: number;
  altitudeM?: number;
  batteryPct?: number;
  isMock?: boolean;
  recordedAt: string;
}

/** Fix 11: the phone's upload token for one GPS session (only its sha256 is stored). */
const hashUploadToken = (t: string) => createHash('sha256').update(t).digest('hex');
const OPEN_JOB = ['ASSIGNED', 'CONFIRMED', 'TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING'];
/** Late offline points are still accepted this long after the session ended. */
const LATE_POINTS_MS = 6 * 3600_000;

/**
 * Driver starts tracking. Requires explicit consent timestamp from the in-app notice.
 * Fix 11:
 *  - returns `uploadToken` (once per call; a new call replaces it): the phone sends its points with
 *    it, so the position keeps arriving when the driver logs out or another user logs in on the phone;
 *    the token stops working when the session ends (job finished/cancelled, driver stopped) or expires;
 *  - an ACTIVE session for ANOTHER job is ended first (it used to be reused, so the new job got no track);
 *  - the session's truck is refreshed from the job (it stayed empty when the job had no truck yet).
 */
export async function startSession(user: AuthUser, input: { jobId?: string; vehicleId?: string; consentAt: string }) {
  if (!user.employeeId) throw new AppError(403, 'FORBIDDEN', 'Not an employee account');
  if (input.jobId) {
    const a = await prisma.jobAssignment.findFirst({ where: { jobId: input.jobId, employeeId: user.employeeId, status: { notIn: ['DECLINED', 'REMOVED'] } } });
    if (!a) throw NotFound('Job');
  }
  const job = input.jobId ? await prisma.movingJob.findUnique({ where: { id: input.jobId }, select: { vehicleId: true, scheduledEnd: true, status: true } }) : null;
  if (job && !OPEN_JOB.includes(job.status)) throw new AppError(409, 'JOB_CLOSED', 'This job is already finished');
  const vehicleId = input.vehicleId ?? job?.vehicleId ?? null;
  const token = randomBytes(32).toString('base64url');
  // valid until the job's planned end + 12 h (late jobs), at least 24 h from now
  const expires = new Date(Math.max(Date.now() + 24 * 3600_000, (job?.scheduledEnd?.getTime() ?? 0) + 12 * 3600_000));
  const tokenData = { uploadTokenHash: hashUploadToken(token), uploadTokenExpiresAt: expires };

  const existing = await prisma.gpsTrackingSession.findFirst({ where: { driverId: user.employeeId, status: 'ACTIVE' } });
  let session: GpsTrackingSession;
  if (existing && (existing.jobId ?? null) === (input.jobId ?? null)) {
    session = await prisma.gpsTrackingSession.update({ where: { id: existing.id }, data: { ...tokenData, vehicleId: vehicleId ?? existing.vehicleId } });
  } else {
    if (existing) await prisma.gpsTrackingSession.update({ where: { id: existing.id }, data: { status: 'ENDED', endedAt: new Date(), endReason: 'NEW_JOB' } });
    session = await prisma.gpsTrackingSession.create({
      data: {
        driverId: user.employeeId, jobId: input.jobId, vehicleId,
        source: 'PHONE', startedAt: new Date(), consentAt: new Date(input.consentAt),
        intervalSec: await getSetting<number>('gps.phone_interval_seconds', 15), ...tokenData,
      },
    });
  }
  const { uploadTokenHash: _h, ...safe } = session;
  return { ...safe, uploadToken: token };
}

export async function stopSession(user: AuthUser, sessionId: string, reason: string) {
  const s = await prisma.gpsTrackingSession.findUnique({ where: { id: sessionId } });
  if (!s || s.driverId !== user.employeeId) throw NotFound('Session');
  const { uploadTokenHash: _h, ...ended } = await prisma.gpsTrackingSession.update({ where: { id: sessionId }, data: { status: 'ENDED', endedAt: new Date(), endReason: reason } });
  return ended;
}

/**
 * Batch ingest from a driver's phone (live or flushed from the offline queue).
 * Points are deduped by (session_id, client_point_id, recorded_at) => replays are harmless.
 */
export async function ingestPhoneBatch(user: AuthUser, sessionId: string, points: PhonePoint[]) {
  const s = await prisma.gpsTrackingSession.findUnique({ where: { id: sessionId } });
  if (!s || s.driverId !== user.employeeId) throw NotFound('Session'); // a driver can only write their own track
  return ingestForSession(s, points);
}

/**
 * Fix 11 — points sent with the session's upload token (no user login needed). Works while the
 * session is active, and for late offline points up to 6 h after it ended; never after the token expired.
 */
export async function ingestWithUploadToken(token: string, points: PhonePoint[]) {
  const s = token.length >= 40 ? await prisma.gpsTrackingSession.findUnique({ where: { uploadTokenHash: hashUploadToken(token) } }) : null;
  const now = Date.now();
  if (!s || !s.uploadTokenExpiresAt || s.uploadTokenExpiresAt.getTime() < now) throw new AppError(401, 'TRACKING_TOKEN_INVALID', 'Location sharing has ended for this job');
  if (s.status === 'ENDED' && (s.endedAt?.getTime() ?? 0) + LATE_POINTS_MS < now) throw new AppError(410, 'TRACKING_ENDED', 'Location sharing has ended for this job');
  return { ...(await ingestForSession(s, points)), active: s.status === 'ACTIVE' };
}

async function ingestForSession(s: GpsTrackingSession, points: PhonePoint[]) {
  // Fix 11: the truck is the JOB's current truck (it may have been chosen or changed after the
  // driver started); before, points of a session started without a truck never showed on any map.
  if (s.jobId) {
    const j = await prisma.movingJob.findUnique({ where: { id: s.jobId }, select: { vehicleId: true } });
    if (j?.vehicleId && j.vehicleId !== s.vehicleId) s = await prisma.gpsTrackingSession.update({ where: { id: s.id }, data: { vehicleId: j.vehicleId } });
  }
  if (s.status === 'ENDED') {
    // Late offline points for an ended session are still accepted if they fall inside it.
    points = points.filter((p) => new Date(p.recordedAt) <= (s.endedAt ?? new Date()));
  }
  const now = Date.now();
  const sorted = [...points]
    .filter((p) => new Date(p.recordedAt).getTime() <= now + 5 * 60_000) // future fixes = bad clock
    .sort((a, b) => a.recordedAt.localeCompare(b.recordedAt));

  let prev: { lat: number; lng: number; at: Date } | null = null;
  const accepted: PhonePoint[] = [];
  const rejected: { clientPointId: string; reason: string }[] = [];
  for (const p of sorted) {
    const at = new Date(p.recordedAt);
    if (p.isMock) { rejected.push({ clientPointId: p.clientPointId, reason: 'MOCK_LOCATION' }); continue; }
    if ((p.accuracyM ?? 0) > 500) { rejected.push({ clientPointId: p.clientPointId, reason: 'LOW_ACCURACY' }); continue; }
    if (!isPlausibleJump(prev, { lat: p.lat, lng: p.lng, at })) { rejected.push({ clientPointId: p.clientPointId, reason: 'IMPLAUSIBLE_JUMP' }); continue; }
    accepted.push(p);
    prev = { lat: p.lat, lng: p.lng, at };
  }

  if (accepted.length) {
    // Single multi-row insert; ON CONFLICT DO NOTHING provides idempotency.
    const values = accepted.map((p) => Prisma.sql`(
      'PHONE', ${s.vehicleId}::uuid, ${s.driverId}::uuid, NULL, ${s.id}::uuid, ${s.jobId}::uuid,
      ${p.lat}, ${p.lng}, ${p.accuracyM ?? null}, ${p.speedKmh ?? null}, ${p.heading ?? null}, ${p.altitudeM ?? null},
      ${p.batteryPct ?? null}, false, ${new Date(p.recordedAt)}, now(), ${p.clientPointId})`);
    await prisma.$executeRaw`
      INSERT INTO gps_locations (source, vehicle_id, driver_id, device_id, session_id, job_id, latitude, longitude, accuracy_m,
                                 speed_kmh, heading, altitude_m, battery_pct, is_mock, recorded_at, received_at, client_point_id)
      VALUES ${Prisma.join(values)}
      ON CONFLICT DO NOTHING`;

    const last = accepted[accepted.length - 1]!;
    if (s.vehicleId) await updateVehicleLastPosition(s.vehicleId, last.lat, last.lng, new Date(last.recordedAt), 'PHONE');
    emitPosition({ vehicleId: s.vehicleId, driverId: s.driverId, jobId: s.jobId, source: 'PHONE', lat: last.lat, lng: last.lng, speedKmh: last.speedKmh, heading: last.heading, accuracyM: last.accuracyM, recordedAt: last.recordedAt });
    await evaluateAlerts(s, accepted);
  }
  return { accepted: accepted.length, rejected };
}

/** Device fixes from any provider adapter. */
export async function ingestDeviceFixes(provider: string, fixes: NormalizedFix[]) {
  let stored = 0;
  for (const f of fixes) {
    const device = await prisma.gpsDevice.findUnique({ where: { provider_externalId: { provider, externalId: f.externalDeviceId } } });
    if (!device || !device.isActive) continue; // unknown devices are ignored (and logged by caller)
    const activeJob = device.vehicleId
      ? await prisma.movingJob.findFirst({ where: { vehicleId: device.vehicleId, status: { in: ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING'] } }, select: { id: true } })
      : null;
    await prisma.$executeRaw`
      INSERT INTO gps_locations (source, vehicle_id, device_id, job_id, latitude, longitude, accuracy_m, speed_kmh, heading, altitude_m, battery_pct, recorded_at, received_at, client_point_id)
      VALUES ('DEVICE', ${device.vehicleId}::uuid, ${device.id}::uuid, ${activeJob?.id ?? null}::uuid, ${f.latitude}, ${f.longitude}, ${f.accuracyM ?? null},
              ${f.speedKmh ?? null}, ${f.heading ?? null}, ${f.altitudeM ?? null}, ${f.batteryPct ?? null}, ${f.recordedAt}, now(),
              ${`${device.id}:${f.recordedAt.toISOString()}`})
      ON CONFLICT DO NOTHING`;
    await prisma.gpsDevice.update({ where: { id: device.id }, data: { lastSeenAt: new Date() } });
    if (device.vehicleId) {
      await updateVehicleLastPosition(device.vehicleId, f.latitude, f.longitude, f.recordedAt, 'DEVICE');
      emitPosition({ vehicleId: device.vehicleId, driverId: null, jobId: activeJob?.id ?? null, source: 'DEVICE', lat: f.latitude, lng: f.longitude, speedKmh: f.speedKmh, heading: f.heading, accuracyM: f.accuracyM, recordedAt: f.recordedAt.toISOString() });
    }
    stored++;
  }
  return { stored };
}

/** Only move "last position" forward in time — an old offline batch must not overwrite a newer fix. */
async function updateVehicleLastPosition(vehicleId: string, lat: number, lng: number, at: Date, source: 'PHONE' | 'DEVICE') {
  await prisma.$executeRaw`
    UPDATE vehicles SET last_latitude = ${lat}, last_longitude = ${lng}, last_location_at = ${at}, last_location_source = ${source}::"GpsSource"
    WHERE id = ${vehicleId}::uuid AND (last_location_at IS NULL OR last_location_at < ${at})`;
}

async function evaluateAlerts(s: { id: string; vehicleId: string | null; driverId: string; jobId: string | null }, pts: PhonePoint[]) {
  const limit = await getSetting<number>('gps.speed_limit_kmh', 80);
  const over = pts.find((p) => (p.speedKmh ?? 0) > limit);
  if (over) {
    const alert = await prisma.gpsAlert.create({ data: { type: 'SPEEDING', vehicleId: s.vehicleId, driverId: s.driverId, jobId: s.jobId, latitude: over.lat, longitude: over.lng, value: over.speedKmh, occurredAt: new Date(over.recordedAt) } });
    emitAlert(alert);
  }
  if (!s.jobId) return;
  // Geofence arrival detection -> suggest status to the driver app (does NOT auto-change status).
  const fences = await prisma.geofence.findMany({ where: { jobId: s.jobId, isActive: true } });
  const last = pts[pts.length - 1]!;
  for (const g of fences) {
    if (distanceM(last.lat, last.lng, Number(g.latitude), Number(g.longitude)) <= g.radiusM) {
      const recent = await prisma.gpsAlert.findFirst({ where: { geofenceId: g.id, type: 'GEOFENCE_ENTER', occurredAt: { gte: new Date(Date.now() - 3600_000) } } });
      if (!recent) {
        const alert = await prisma.gpsAlert.create({ data: { type: 'GEOFENCE_ENTER', geofenceId: g.id, vehicleId: s.vehicleId, driverId: s.driverId, jobId: s.jobId, latitude: last.lat, longitude: last.lng, occurredAt: new Date(last.recordedAt) } });
        emitAlert(alert);
      }
    }
  }
}

/** Live fleet board: freshest valid fix per vehicle + honest signal state. */
export async function liveFleet(now = new Date()) {
  const liveSec = await getSetting<number>('gps.live_threshold_seconds', 120);
  const offSec = await getSetting<number>('gps.offline_threshold_seconds', 900);
  const vehicles = await prisma.vehicle.findMany({
    where: { isActive: true, deletedAt: null },
    include: {
      gpsDevice: { select: { provider: true, isActive: true, lastSeenAt: true } },
      jobs: {
        where: { status: { in: ['ASSIGNED', 'TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING'] } },
        take: 1, orderBy: { scheduledStart: 'asc' },
        include: { customer: { select: { fullName: true } }, assignments: { where: { role: 'DRIVER' }, include: { employee: { select: { id: true, fullName: true, phone: true } } } } },
      },
    },
  });
  const locIds = vehicles.flatMap((v) => v.jobs.flatMap((j) => [j.pickupLocationId, j.destinationLocationId]));
  const locs = new Map((await prisma.location.findMany({ where: { id: { in: locIds } } })).map((l) => [l.id, l]));
  return vehicles.map((v) => {
    const job = v.jobs[0];
    const state = signalState(v.lastLocationAt, now, liveSec, offSec);
    return {
      vehicleId: v.id, registrationNumber: v.registrationNumber, name: v.name, status: v.status,
      driver: job?.assignments[0]?.employee ?? null,
      job: job ? { id: job.id, number: job.number, customer: job.customer.fullName, status: job.status, pickup: locs.get(job.pickupLocationId), destination: locs.get(job.destinationLocationId) } : null,
      position: v.lastLatitude ? { lat: Number(v.lastLatitude), lng: Number(v.lastLongitude), at: v.lastLocationAt, source: v.lastLocationSource } : null,
      signal: state,
      ageSeconds: v.lastLocationAt ? Math.round((now.getTime() - v.lastLocationAt.getTime()) / 1000) : null,
      hasDevice: !!v.gpsDevice?.isActive,
    };
  });
}

export async function vehicleHistory(vehicleId: string, localDate: { year: number; month: number; day: number }) {
  const { start, end } = addisDayRange(localDate);
  const points = await prisma.$queryRaw<{ lat: number; lng: number; speed: number | null; source: string; recorded_at: Date }[]>`
    SELECT latitude::float AS lat, longitude::float AS lng, speed_kmh::float AS speed, source::text, recorded_at
    FROM gps_locations WHERE vehicle_id = ${vehicleId}::uuid AND recorded_at >= ${start} AND recorded_at < ${end}
    ORDER BY recorded_at`;
  let km = 0;
  for (let i = 1; i < points.length; i++) km += distanceM(points[i - 1]!.lat, points[i - 1]!.lng, points[i]!.lat, points[i]!.lng) / 1000;
  const stops = detectStops(points);
  return { points, distanceKm: Number(km.toFixed(2)), stops };
}

/** Stop = consecutive points within 100 m spanning >= 5 minutes. */
export function detectStops(points: { lat: number; lng: number; recorded_at: Date }[], radiusM = 100, minMinutes = 5) {
  const stops: { lat: number; lng: number; from: Date; to: Date; minutes: number }[] = [];
  let i = 0;
  while (i < points.length) {
    let j = i + 1;
    while (j < points.length && distanceM(points[i]!.lat, points[i]!.lng, points[j]!.lat, points[j]!.lng) <= radiusM) j++;
    const mins = (points[j - 1]!.recorded_at.getTime() - points[i]!.recorded_at.getTime()) / 60000;
    if (mins >= minMinutes) stops.push({ lat: points[i]!.lat, lng: points[i]!.lng, from: points[i]!.recorded_at, to: points[j - 1]!.recorded_at, minutes: Math.round(mins) });
    i = j;
  }
  return stops;
}

export function assertSessionOwner(sessionDriverId: string, user: AuthUser) {
  if (sessionDriverId !== user.employeeId) throw Conflict('NOT_SESSION_OWNER', 'Not your tracking session');
}
