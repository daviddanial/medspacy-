import type { NextFunction, Request, Response } from 'express';
import jwt from 'jsonwebtoken';
import { env } from '../config/env.js';
import { prisma } from '../lib/prisma.js';
import { AppError } from '../lib/errors.js';
import type { PermissionCode } from './permissions.js';

export interface AuthUser {
  id: string;
  role: string;
  employeeId: string | null;
  permissions: Set<PermissionCode>;
}

declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Express {
    interface Request {
      user?: AuthUser;
      requestId?: string;
    }
  }
}

// Short-lived cache so that deactivation / permission changes apply within 30s.
const cache = new Map<string, { user: AuthUser; at: number }>();
const TTL_MS = 30_000;
export const invalidateAuthCache = (userId: string) => cache.delete(userId);

export async function loadAuthUser(userId: string): Promise<AuthUser | null> {
  const hit = cache.get(userId);
  if (hit && Date.now() - hit.at < TTL_MS) return hit.user;

  const u = await prisma.user.findFirst({
    where: { id: userId, status: 'ACTIVE', deletedAt: null },
    include: {
      role: { include: { permissions: { include: { permission: true } } } },
      grants: { include: { permission: true } },
      employee: { select: { id: true } },
    },
  });
  if (!u) return null;
  const now = new Date();
  const perms = new Set<PermissionCode>([
    ...u.role.permissions.map((rp) => rp.permission.code as PermissionCode),
    ...u.grants.filter((g) => !g.expiresAt || g.expiresAt > now).map((g) => g.permission.code as PermissionCode),
  ]);
  const user: AuthUser = { id: u.id, role: u.role.code, employeeId: u.employee?.id ?? null, permissions: perms };
  cache.set(userId, { user, at: Date.now() });
  return user;
}

export async function authenticate(req: Request, _res: Response, next: NextFunction) {
  try {
    const header = req.headers.authorization;
    if (!header?.startsWith('Bearer ')) throw new AppError(401, 'UNAUTHENTICATED', 'Missing bearer token');
    const payload = jwt.verify(header.slice(7), env.JWT_ACCESS_SECRET, { algorithms: ['HS256'] }) as { sub: string };
    const user = await loadAuthUser(payload.sub);
    if (!user) throw new AppError(401, 'UNAUTHENTICATED', 'Account inactive');
    req.user = user;
    next();
  } catch (e) {
    next(e instanceof AppError ? e : new AppError(401, 'UNAUTHENTICATED', 'Invalid or expired token'));
  }
}
