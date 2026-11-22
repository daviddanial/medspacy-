import type { NextFunction, Request, Response } from 'express';
import { prisma } from '../lib/prisma.js';
import { sha256 } from '../lib/crypto.js';
import { Conflict } from '../lib/errors.js';

/**
 * Every mutating request from the app sends `Idempotency-Key: <uuid v4 operation id>`.
 * Offline-queued operations reuse the SAME key on every retry, so replays return the
 * original response instead of creating duplicates (double payments, double expenses).
 */
export async function idempotency(req: Request, res: Response, next: NextFunction) {
  if (!['POST', 'PUT', 'PATCH', 'DELETE'].includes(req.method)) return next();
  const key = req.header('Idempotency-Key');
  if (!key || !req.user) return next();

  const hash = sha256(JSON.stringify(req.body ?? {}));
  const existing = await prisma.idempotencyKey.findUnique({ where: { key } });
  if (existing) {
    if (existing.userId !== req.user.id || existing.requestHash !== hash) {
      return next(Conflict('IDEMPOTENCY_KEY_REUSED', 'Idempotency-Key was used for a different request'));
    }
    res.setHeader('Idempotent-Replayed', 'true');
    return res.status(existing.responseCode).json(existing.responseBody);
  }

  const originalJson = res.json.bind(res);
  res.json = (body: unknown) => {
    if (res.statusCode < 500) {
      prisma.idempotencyKey
        .create({
          data: {
            key, userId: req.user!.id, method: req.method, path: req.originalUrl,
            requestHash: hash, responseCode: res.statusCode, responseBody: body as object,
          },
        })
        .catch(() => undefined); // a concurrent duplicate lost the race: the unique PK protects us
    }
    return originalJson(body);
  };
  next();
}
