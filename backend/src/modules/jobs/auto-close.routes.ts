import { Router } from 'express';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { requireAnyPermission, requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { recentlyAutoClosed, runAutoClose } from './auto-close.service.js';

/** Fix 08 (B) — /api/v1/auto-close/recent (review list) and /auto-close/run (run now; also every 30 min). */
export const autoCloseRouter = Router();
autoCloseRouter.get('/recent', requireAnyPermission(P.JOBS_READ_ALL, P.JOBS_COMPLETE_APPROVE), validate({ query: z.object({ days: z.coerce.number().int().min(1).max(60).default(7) }) }),
  async (req, res, next) => { try { res.json(await recentlyAutoClosed(Number((req.query as { days?: number }).days ?? 7))); } catch (e) { next(e); } });
autoCloseRouter.post('/run', requirePermission(P.JOBS_WRITE), async (_req, res, next) => { try { res.json(await runAutoClose()); } catch (e) { next(e); } });
