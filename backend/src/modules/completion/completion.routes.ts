import { Router } from 'express';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { ConfirmInput } from './completion-evidence.js';
import * as svc from './completion.service.js';

export const completionRouter = Router();
const Id = z.object({ id: z.string().uuid() });

completionRouter.get('/completions/pending', requirePermission(P.JOBS_COMPLETE_APPROVE), async (_req, res, next) => {
  try { res.json(await svc.reviewQueue()); } catch (e) { next(e); }
});

completionRouter.post('/jobs/:id/completion', requirePermission(P.JOBS_COMPLETE_SUBMIT),
  validate({
    params: Id,
    body: z.object({
      operationId: z.string().uuid(),
      occurredAt: z.string().datetime(),
      pin: z.object({ lat: z.number().min(-90).max(90), lng: z.number().min(-180).max(180), source: z.enum(['GPS_CONFIRMED', 'MANUAL_ADJUSTED']) }),
      gpsFix: z.object({ lat: z.number().min(-90).max(90), lng: z.number().min(-180).max(180), accuracyM: z.number().min(0), recordedAt: z.string().datetime(), isMock: z.boolean().optional() }).nullable().optional(),
      recipientName: z.string().trim().max(120).optional(),
      note: z.string().trim().max(1000).optional(),
      photoKeys: z.array(z.string().max(200)).max(10).optional(),
    }),
  }),
  async (req, res, next) => { try { res.status(201).json(await svc.submitCompletion(req, req.params.id!, req.body)); } catch (e) { next(e); } });

completionRouter.post('/jobs/:id/completion/confirm', requirePermission(P.JOBS_COMPLETE_APPROVE),
  validate({ params: Id, body: ConfirmInput }),
  async (req, res, next) => { try { res.json(await svc.confirmCompletion(req, req.params.id!, req.body)); } catch (e) { next(e); } });

completionRouter.post('/jobs/:id/completion/reject', requirePermission(P.JOBS_COMPLETE_APPROVE),
  validate({ params: Id, body: z.object({ reason: z.string().trim().min(5).max(500), operationId: z.string().uuid() }) }),
  async (req, res, next) => { try { res.json(await svc.rejectCompletion(req, req.params.id!, req.body.reason, req.body.operationId)); } catch (e) { next(e); } });
