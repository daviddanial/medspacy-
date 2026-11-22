import argon2 from 'argon2';
import jwt from 'jsonwebtoken';
import { randomUUID } from 'node:crypto';
import { env } from '../../config/env.js';
import { prisma } from '../../lib/prisma.js';
import { AppError } from '../../lib/errors.js';
import { randomToken, sha256 } from '../../lib/crypto.js';
import { invalidateAuthCache, loadAuthUser } from '../../middleware/auth.js';

const MAX_FAILED = 5;
const LOCK_MINUTES = 15;

const DUMMY_HASH = argon2.hash('timing-equaliser-not-a-password', { type: argon2.argon2id });

export const hashPassword = (pw: string) => argon2.hash(pw, { type: argon2.argon2id, memoryCost: 19456, timeCost: 2, parallelism: 1 });

function signAccess(userId: string, role: string) {
  return jwt.sign({ sub: userId, role }, env.JWT_ACCESS_SECRET, { algorithm: 'HS256', expiresIn: env.JWT_ACCESS_TTL as jwt.SignOptions['expiresIn'] });
}

async function issueRefresh(userId: string, familyId: string, meta: { deviceId?: string; ip?: string; ua?: string }) {
  const token = randomToken();
  const row = await prisma.refreshToken.create({
    data: {
      userId, familyId, tokenHash: sha256(token), deviceId: meta.deviceId, ip: meta.ip, userAgent: meta.ua,
      expiresAt: new Date(Date.now() + env.JWT_REFRESH_TTL_DAYS * 86400_000),
    },
  });
  return { token, id: row.id };
}

async function sessionPayload(userId: string, familyId: string, meta: { deviceId?: string; ip?: string; ua?: string }) {
  const user = await loadAuthUser(userId);
  if (!user) throw new AppError(401, 'UNAUTHENTICATED', 'Account inactive');
  const refresh = await issueRefresh(userId, familyId, meta);
  const u = await prisma.user.findUniqueOrThrow({ where: { id: userId }, include: { employee: true } });
  return {
    accessToken: signAccess(userId, user.role),
    refreshToken: refresh.token,
    user: {
      id: u.id, username: u.username, role: user.role, employeeId: user.employeeId,
      fullName: u.employee?.fullName ?? u.username, mustChangePassword: u.mustChangePassword,
      preferredLocale: u.preferredLocale, preferredCalendar: u.preferredCalendar,
      permissions: [...user.permissions],
    },
  };
}

export async function login(username: string, password: string, meta: { deviceId?: string; ip?: string; ua?: string }) {
  const u = await prisma.user.findFirst({ where: { OR: [{ username }, { phone: username }], deletedAt: null } });
  // Same error + comparable timing for unknown user and wrong password.
  const ok = await argon2.verify(u?.passwordHash ?? (await DUMMY_HASH), password).catch(() => false);

  if (!u || u.status !== 'ACTIVE' || (u.lockedUntil && u.lockedUntil > new Date())) {
    throw new AppError(401, 'INVALID_CREDENTIALS', 'Invalid username or password');
  }
  if (!ok) {
    const failed = u.failedLoginCount + 1;
    await prisma.user.update({
      where: { id: u.id },
      data: { failedLoginCount: failed, lockedUntil: failed >= MAX_FAILED ? new Date(Date.now() + LOCK_MINUTES * 60_000) : null },
    });
    await prisma.auditLog.create({ data: { actorId: u.id, action: 'LOGIN_FAILED', entityType: 'user', entityId: u.id, ip: meta.ip } });
    throw new AppError(401, 'INVALID_CREDENTIALS', 'Invalid username or password');
  }
  await prisma.user.update({ where: { id: u.id }, data: { failedLoginCount: 0, lockedUntil: null, lastLoginAt: new Date() } });
  await prisma.auditLog.create({ data: { actorId: u.id, action: 'LOGIN', entityType: 'user', entityId: u.id, ip: meta.ip } });
  return sessionPayload(u.id, randomUUID(), meta);
}

/** Rotation with reuse detection: presenting an already-rotated token kills the whole family. */
export async function refresh(token: string, meta: { deviceId?: string; ip?: string; ua?: string }) {
  const row = await prisma.refreshToken.findUnique({ where: { tokenHash: sha256(token) } });
  if (!row) throw new AppError(401, 'INVALID_REFRESH', 'Invalid refresh token');
  if (row.revokedAt) {
    await prisma.refreshToken.updateMany({ where: { familyId: row.familyId, revokedAt: null }, data: { revokedAt: new Date() } });
    await prisma.auditLog.create({ data: { actorId: row.userId, action: 'REFRESH_REUSE_DETECTED', entityType: 'user', entityId: row.userId, ip: meta.ip } });
    throw new AppError(401, 'INVALID_REFRESH', 'Session revoked, please sign in again');
  }
  if (row.expiresAt < new Date()) throw new AppError(401, 'INVALID_REFRESH', 'Refresh token expired');

  const next = await sessionPayload(row.userId, row.familyId, meta);
  const nextRow = await prisma.refreshToken.findUniqueOrThrow({ where: { tokenHash: sha256(next.refreshToken) } });
  await prisma.refreshToken.update({ where: { id: row.id }, data: { revokedAt: new Date(), replacedBy: nextRow.id } });
  return next;
}

export async function logout(token: string) {
  const row = await prisma.refreshToken.findUnique({ where: { tokenHash: sha256(token) } });
  if (row) await prisma.refreshToken.updateMany({ where: { familyId: row.familyId, revokedAt: null }, data: { revokedAt: new Date() } });
}

export async function changePassword(userId: string, current: string, next: string) {
  const u = await prisma.user.findUniqueOrThrow({ where: { id: userId } });
  if (!(await argon2.verify(u.passwordHash, current))) throw new AppError(400, 'WRONG_PASSWORD', 'Current password is incorrect');
  await prisma.user.update({ where: { id: userId }, data: { passwordHash: await hashPassword(next), mustChangePassword: false } });
  await prisma.refreshToken.updateMany({ where: { userId, revokedAt: null }, data: { revokedAt: new Date() } });
  invalidateAuthCache(userId);
}
