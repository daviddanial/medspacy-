import type { NextFunction, Request, Response } from 'express';
import type { Prisma } from '@prisma/client';
import { prisma } from '../lib/prisma.js';
import { Forbidden, NotFound } from '../lib/errors.js';
import { P, type PermissionCode } from './permissions.js';
import type { AuthUser } from './auth.js';

/** Route guard: caller must hold ALL listed permissions. */
export const requirePermission =
  (...codes: PermissionCode[]) =>
  (req: Request, _res: Response, next: NextFunction) => {
    const user = req.user;
    if (!user || !codes.every((c) => user.permissions.has(c))) return next(Forbidden());
    next();
  };

/** Route guard: caller must hold AT LEAST ONE of the listed permissions. */
export const requireAnyPermission =
  (...codes: PermissionCode[]) =>
  (req: Request, _res: Response, next: NextFunction) => {
    const user = req.user;
    if (!user || !codes.some((c) => user.permissions.has(c))) return next(Forbidden());
    next();
  };

export const can = (user: AuthUser, code: PermissionCode) => user.permissions.has(code);

/**
 * Row-level scope for jobs. Users without JOBS_READ_ALL can only touch jobs they are
 * actively assigned to. Returns 404 (not 403) so IDs of other jobs are not confirmed.
 */
export async function assertJobAccess(user: AuthUser, jobId: string): Promise<void> {
  if (can(user, P.JOBS_READ_ALL)) return;
  if (!user.employeeId || !can(user, P.JOBS_READ_ASSIGNED)) throw NotFound('Job');
  const assigned = await prisma.jobAssignment.findFirst({
    where: { jobId, employeeId: user.employeeId, status: { notIn: ['DECLINED', 'REMOVED'] } },
    select: { id: true },
  });
  if (!assigned) throw NotFound('Job');
}

/** Prisma where-clause fragment restricting job lists to the caller's scope. */
export function jobScopeWhere(user: AuthUser): Prisma.MovingJobWhereInput {
  if (can(user, P.JOBS_READ_ALL)) return {};
  return { assignments: { some: { employeeId: user.employeeId ?? '00000000-0000-0000-0000-000000000000', status: { notIn: ['DECLINED', 'REMOVED'] } } } };
}

/**
 * Field-level redaction. Applied in every serializer so a driver can never receive price,
 * balance or salary fields — even by calling the API directly.
 */
export function redactJob<T extends Record<string, unknown>>(user: AuthUser, job: T): Partial<T> {
  const out: Record<string, unknown> = { ...job };
  if (!can(user, P.JOBS_PRICE_READ)) {
    for (const k of ['agreedPrice', 'priceAdjustmentsTotal', 'revenue', 'cashReceived', 'advanceReceived', 'outstanding', 'payments', 'expenses']) delete out[k];
  }
  if (!can(user, P.CUSTOMERS_READ_ALL)) {
    // Assigned crew still need name + phone to do the job; strip everything else.
    if (out.customer && typeof out.customer === 'object') {
      const c = out.customer as Record<string, unknown>;
      out.customer = { id: c.id, fullName: c.fullName, primaryPhone: c.primaryPhone, alternativePhone: c.alternativePhone };
    }
  }
  return out as Partial<T>;
}

export function redactEmployee<T extends Record<string, unknown>>(user: AuthUser, e: T): Partial<T> {
  const out: Record<string, unknown> = { ...e };
  if (!can(user, P.SALARIES_READ)) {
    delete out.monthlySalary;
    delete out.dailyWageRate;
  }
  if (!can(user, P.EMPLOYEES_READ_ALL)) {
    delete out.nationalId;
    delete out.emergencyContactName;
    delete out.emergencyContactPhone;
  }
  return out as Partial<T>;
}
