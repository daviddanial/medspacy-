import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { authenticate } from '../../middleware/auth.js';
import * as svc from './auth.service.js';

export const authRouter = Router();

const loginLimiter = rateLimit({ windowMs: 15 * 60_000, limit: 10, standardHeaders: true, legacyHeaders: false });

// Password policy: 10+ chars, not all digits. Phones are typed on small keyboards, keep it humane.
const Password = z.string().min(10).max(128).refine((p) => !/^\d+$/.test(p), 'Password must not be only digits');

authRouter.post('/login', loginLimiter,
  validate({ body: z.object({ username: z.string().min(3).max(64), password: z.string().min(1).max(128), deviceId: z.string().max(128).optional() }) }),
  async (req, res, next) => {
    try {
      res.json(await svc.login(req.body.username, req.body.password, { deviceId: req.body.deviceId, ip: req.ip, ua: req.get('user-agent') }));
    } catch (e) { next(e); }
  });

authRouter.post('/refresh', rateLimit({ windowMs: 60_000, limit: 30 }),
  validate({ body: z.object({ refreshToken: z.string().min(20), deviceId: z.string().optional() }) }),
  async (req, res, next) => {
    try { res.json(await svc.refresh(req.body.refreshToken, { deviceId: req.body.deviceId, ip: req.ip, ua: req.get('user-agent') })); }
    catch (e) { next(e); }
  });

authRouter.post('/logout', validate({ body: z.object({ refreshToken: z.string() }) }), async (req, res, next) => {
  try { await svc.logout(req.body.refreshToken); res.status(204).end(); } catch (e) { next(e); }
});

authRouter.post('/change-password', authenticate,
  validate({ body: z.object({ currentPassword: z.string(), newPassword: Password }) }),
  async (req, res, next) => {
    try { await svc.changePassword(req.user!.id, req.body.currentPassword, req.body.newPassword); res.status(204).end(); }
    catch (e) { next(e); }
  });
