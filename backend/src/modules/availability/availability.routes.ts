import { Router } from 'express';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { requireAnyPermission, requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { SLOT_PARTS } from './day-slots.js';
import * as svc from './availability.service.js';

export const availabilityRouter = Router();
const Ymd = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const canSee = requireAnyPermission(P.APPOINTMENTS_READ_ALL, P.JOBS_READ_ALL);

/** GET /availability/month?calendar=ethiopian&year=2019&month=3  → heat map for Hidar 2019 */
availabilityRouter.get('/month', canSee,
  validate({ query: z.object({ calendar: z.enum(['ethiopian', 'gregorian']).default('ethiopian'), year: z.coerce.number().int().min(1900).max(2200), month: z.coerce.number().int().min(1).max(13) }) }),
  async (req, res, next) => {
    try {
      const q = req.query as unknown as { calendar: 'ethiopian' | 'gregorian'; year: number; month: number };
      if (q.calendar === 'gregorian' && q.month > 12) return res.status(422).json({ error: { code: 'VALIDATION_FAILED', message: 'Gregorian month is 1..12' } });
      res.setHeader('Cache-Control', 'private, max-age=15');
      res.json(await svc.monthHeat(q.calendar, q.year, q.month));
    } catch (e) { next(e); }
  });

/** GET /availability/day?date=2026-11-22 → every vehicle × morning/afternoon */
availabilityRouter.get('/day', canSee, validate({ query: z.object({ date: Ymd }) }), async (req, res, next) => {
  try { res.json(await svc.dayBoard(String(req.query.date))); } catch (e) { next(e); }
});

/** POST /availability/vehicles/:id/blocks  { fromDate, toDate, part?, reason } */
availabilityRouter.post('/vehicles/:id/blocks', requirePermission(P.VEHICLES_WRITE),
  validate({ params: z.object({ id: z.string().uuid() }), body: z.object({ fromDate: Ymd, toDate: Ymd, part: z.enum(SLOT_PARTS).optional(), reason: z.string().trim().min(3).max(200) }) }),
  async (req, res, next) => {
    try { res.status(201).json(await svc.blockVehicle(req, req.params.id!, req.body)); } catch (e) { next(e); }
  });
