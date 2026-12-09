import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { AppError } from '../../lib/errors.js';
import * as gps from './gps.service.js';
import { getProvider } from './providers/provider.js';

/** Authenticated routes (driver app + admin map). */
export const gpsRouter = Router();

gpsRouter.post('/sessions', requirePermission(P.GPS_SELF_REPORT),
  validate({ body: z.object({ jobId: z.string().uuid().optional(), vehicleId: z.string().uuid().optional(), consentAt: z.string().datetime() }) }),
  async (req, res, next) => { try { res.status(201).json(await gps.startSession(req.user!, req.body)); } catch (e) { next(e); } });

gpsRouter.post('/sessions/:id/stop', requirePermission(P.GPS_SELF_REPORT),
  validate({ params: z.object({ id: z.string().uuid() }), body: z.object({ reason: z.enum(['DRIVER_STOPPED', 'SHIFT_END', 'PERMISSION_REVOKED', 'JOB_COMPLETED']) }) }),
  async (req, res, next) => { try { res.json(await gps.stopSession(req.user!, req.params.id!, req.body.reason)); } catch (e) { next(e); } });

const Point = z.object({
  clientPointId: z.string().uuid(), lat: z.number().min(-90).max(90), lng: z.number().min(-180).max(180),
  accuracyM: z.number().min(0).optional(), speedKmh: z.number().min(0).max(400).optional(), heading: z.number().min(0).max(360).optional(),
  altitudeM: z.number().optional(), batteryPct: z.number().int().min(0).max(100).optional(), isMock: z.boolean().optional(), recordedAt: z.string().datetime(),
});
gpsRouter.post('/sessions/:id/points', requirePermission(P.GPS_SELF_REPORT),
  validate({ params: z.object({ id: z.string().uuid() }), body: z.object({ points: z.array(Point).min(1).max(500) }) }),
  async (req, res, next) => { try { res.json(await gps.ingestPhoneBatch(req.user!, req.params.id!, req.body.points)); } catch (e) { next(e); } });

gpsRouter.get('/live', requirePermission(P.GPS_LIVE_READ), async (_req, res, next) => {
  try { res.json(await gps.liveFleet()); } catch (e) { next(e); }
});

gpsRouter.get('/vehicles/:id/history', requirePermission(P.GPS_HISTORY_READ),
  validate({ params: z.object({ id: z.string().uuid() }), query: z.object({ date: z.string().regex(/^\d{4}-\d{2}-\d{2}$/) }) }),
  async (req, res, next) => {
    try {
      const [year, month, day] = String(req.query.date).split('-').map(Number) as [number, number, number];
      res.json(await gps.vehicleHistory(req.params.id!, { year, month, day }));
    } catch (e) { next(e); }
  });

/**
 * Fix 11 — POST /api/v1/gps/track   Authorization: Tracking <uploadToken>   { points: [...] }
 * The driver's phone sends the truck's position with the GPS session's own token, NOT with the
 * logged-in user's token. So the position keeps arriving after the driver logs out or when another
 * person logs in on the same phone, and it can never be written as someone else. The token works
 * only for its own session and stops when the job ends.
 */
export const gpsTrackRouter = Router();
gpsTrackRouter.post('/', rateLimit({ windowMs: 60_000, limit: 60 }),
  validate({ body: z.object({ points: z.array(Point).min(1).max(500) }) }),
  async (req, res, next) => {
    try {
      const m = /^Tracking ([A-Za-z0-9_-]{40,64})$/.exec(req.header('authorization') ?? '');
      if (!m) throw new AppError(401, 'TRACKING_TOKEN_INVALID', 'Location sharing has ended for this job');
      res.json(await gps.ingestWithUploadToken(m[1]!, req.body.points));
    } catch (e) { next(e); }
  });

/** Unauthenticated (machine-to-machine) — signature verified per provider. */
export const gpsProviderRouter = Router();
gpsProviderRouter.post('/:provider/webhook', async (req, res, next) => {
  try {
    const adapter = getProvider(req.params.provider!);
    if (!adapter) throw new AppError(404, 'UNKNOWN_PROVIDER', 'Unknown GPS provider');
    if (adapter.verify && !adapter.verify(req)) throw new AppError(401, 'BAD_SIGNATURE', 'Invalid signature');
    res.json(await gps.ingestDeviceFixes(adapter.id, adapter.parse(req.body)));
  } catch (e) { next(e); }
});
