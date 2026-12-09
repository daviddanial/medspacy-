import type { Request } from 'express';
import { financialTx, prisma, type Tx } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { BadRequest, Conflict, Forbidden, NotFound } from '../../lib/errors.js';
import { money, sum, toMoneyString } from '../../lib/money.js';
import { can, assertJobAccess } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { getSetting } from '../settings/settings.service.js';
import { notify } from '../notifications/notification.service.js';

export interface RecordExpenseInput {
  categoryId: string;
  amount: string;
  expenseDate: string; // YYYY-MM-DD (Addis local)
  paymentMethod: 'CASH' | 'TELEBIRR' | 'CBE_BIRR' | 'BANK_TRANSFER' | 'CHEQUE' | 'M_PESA' | 'OTHER';
  jobId?: string;
  employeeId?: string;
  vehicleId?: string;
  vendor?: string;
  receiptNumber?: string;
  description?: string;
  cashAdvanceId?: string;
  attachmentKey?: string;
  operationId: string;
  fuel?: { vehicleId: string; litres: string; pricePerLitre: string; odometerKm: number; station?: string; isFullTank?: boolean; filledAt: string };
}

/**
 * ONE entry point for daily AND monthly expenses. Scope comes from the category, so the
 * same spend cannot be keyed into both screens. Fuel is always recorded here with a fuel
 * detail row (one-to-one), regardless of which screen the user started from.
 */
/** Fix 09: what a driver may record, and for which trucks. */
export const DRIVER_VEHICLE_CODES = ['FUEL_DAILY', 'FUEL_MONTHLY', 'ENGINE_OIL', 'VEHICLE_REPAIR'] as const;

/** Trucks this employee drives: default driver, an open vehicle assignment, or a current/recent job of theirs. */
export async function driverVehicleIds(employeeId: string | null | undefined): Promise<string[]> {
  if (!employeeId) return [];
  const recent = new Date(Date.now() - 3 * 86400_000), soon = new Date(Date.now() + 2 * 86400_000);
  const [own, assigned, jobs] = await Promise.all([
    prisma.vehicle.findMany({ where: { defaultDriverId: employeeId, deletedAt: null }, select: { id: true } }),
    prisma.vehicleAssignment.findMany({ where: { employeeId, OR: [{ endAt: null }, { endAt: { gt: new Date() } }] }, select: { vehicleId: true } }),
    prisma.movingJob.findMany({
      where: { vehicleId: { not: null }, deletedAt: null, status: { not: 'CANCELLED' },
        // jobs around today, or any job he is on right now / just finished (fuel is often bought mid-job)
        OR: [{ scheduledStart: { gte: recent, lt: soon } }, { status: { in: ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING', 'PENDING_APPROVAL'] } }],
        assignments: { some: { employeeId, status: { notIn: ['DECLINED', 'REMOVED'] } } } },
      select: { vehicleId: true },
    }),
  ]);
  return [...new Set([...own.map((v) => v.id), ...assigned.map((a) => a.vehicleId), ...jobs.map((j) => j.vehicleId!)])];
}

/** Fix 09: the expenses I recorded (driver / supervisor "My expenses"), newest first. */
export async function myExpenses(userId: string, days = 60) {
  const rows = await prisma.expense.findMany({
    where: { recordedById: userId, reversalOfId: null, createdAt: { gte: new Date(Date.now() - days * 86400_000) } },
    include: { category: { select: { code: true, nameEn: true } }, vehicle: { select: { registrationNumber: true } }, job: { select: { number: true } } },
    orderBy: { createdAt: 'desc' }, take: 200,
  });
  const photos = new Map((await prisma.receiptImage.groupBy({ by: ['ownerId'], where: { ownerType: 'EXPENSE', ownerId: { in: rows.map((r) => r.id) }, removedAt: null }, _count: { _all: true } })).map((g) => [g.ownerId, g._count._all]));
  return rows.map((e) => ({
    id: e.id, number: e.number, categoryCode: e.category.code, category: e.category.nameEn, amount: e.amount.toString(), date: e.expenseDate.toISOString().slice(0, 10),
    status: e.status, rejectionReason: e.rejectionReason, vehicle: e.vehicle?.registrationNumber ?? null, jobNumber: e.job?.number ?? null, note: e.description, receipts: photos.get(e.id) ?? 0,
  }));
}

export async function recordExpense(req: Request, input: RecordExpenseInput) {
  const prepared = await prepareExpense(req, input);
  return financialTx((tx) => writeExpense(tx, req, input, prepared));
}

type Prepared = { category: { id: string; scope: 'DAILY' | 'MONTHLY' }; autoApprove: boolean };

/** All checks, no writes (Fix 07: shared by the single form and the daily sheet). */
async function prepareExpense(req: Request, input: RecordExpenseInput): Promise<Prepared> {
  const user = req.user!;
  const category = await prisma.expenseCategory.findUnique({ where: { id: input.categoryId } });
  if (!category || !category.isActive) throw NotFound('Expense category');

  if (!can(user, P.EXPENSES_RECORD_ANY)) {
    if (can(user, P.EXPENSES_RECORD_VEHICLE) && (DRIVER_VEHICLE_CODES as readonly string[]).includes(category.code)) {
      // Fix 09: a driver records fuel / engine oil / repair — only for a truck they drive. Goes to approval.
      const vid = input.vehicleId ?? input.fuel?.vehicleId;
      if (!vid) throw BadRequest('VEHICLE_REQUIRED', `${category.nameEn}: choose the truck`);
      if (!(await driverVehicleIds(user.employeeId)).includes(vid)) throw Forbidden('You can record costs only for the truck you drive');
      if (input.jobId) await assertJobAccess(user, input.jobId);
    } else {
      // Supervisors: DAILY scope, own assigned job only.
      if (!can(user, P.EXPENSES_RECORD_JOB) || category.scope !== 'DAILY' || !input.jobId) throw Forbidden();
      await assertJobAccess(user, input.jobId);
    }
  }
  // Fix 07: say what is missing in words (the database trigger enforces the same rules).
  if (category.requiresEmployee && !input.employeeId) throw BadRequest('EMPLOYEE_REQUIRED', `${category.nameEn}: choose who was paid`);
  if (category.requiresJob && !input.jobId) throw BadRequest('JOB_REQUIRED', `${category.nameEn}: choose the job`);
  if (category.requiresVehicle && !input.vehicleId && !input.fuel?.vehicleId) throw BadRequest('VEHICLE_REQUIRED', `${category.nameEn}: choose the truck`);
  // Fix 07: vehicle fuel (MONTHLY) needs litres/price/odometer for the fuel log; fuel bought for a job
  // on the daily sheet ("fuel for the work") may be an amount only.
  if (category.kind === 'FUEL' && category.scope === 'MONTHLY' && !input.fuel) throw BadRequest('FUEL_DETAILS_REQUIRED', 'Litres, price and odometer are required for vehicle fuel');
  if (category.requiresReceiptAbove && money(input.amount).gt(money(category.requiresReceiptAbove)) && !input.attachmentKey) {
    throw BadRequest('RECEIPT_REQUIRED', `A receipt photo is required above ${category.requiresReceiptAbove} ETB`);
  }
  if (input.fuel) {
    const expected = money(input.fuel.litres).times(money(input.fuel.pricePerLitre));
    if (expected.minus(money(input.amount)).abs().gt(1)) throw BadRequest('FUEL_AMOUNT_MISMATCH', 'Amount must equal litres × price per litre');
  }

  // Soft duplicate detection: same vendor + receipt number already recorded.
  if (input.receiptNumber && input.vendor) {
    const dup = await prisma.expense.findFirst({ where: { vendor: input.vendor, receiptNumber: input.receiptNumber, status: { not: 'REJECTED' } } });
    if (dup) throw Conflict('POSSIBLE_DUPLICATE', `Receipt already recorded as ${dup.number}`, { expenseId: dup.id });
  }

  const approvalRequired = await getSetting<boolean>('finance.expense_approval_required', true);
  const autoApprove =
    can(user, P.EXPENSES_APPROVE) ||
    !approvalRequired ||
    (category.autoApproveBelow != null && money(input.amount).lt(money(category.autoApproveBelow)));

  return { category: { id: category.id, scope: category.scope }, autoApprove };
}

async function writeExpense(tx: Tx, req: Request, input: RecordExpenseInput, { category, autoApprove }: Prepared) {
  const user = req.user!;
  {
    const e = await tx.expense.create({
      data: {
        scope: category.scope, categoryId: category.id,
        jobId: input.jobId, employeeId: input.employeeId, vehicleId: input.vehicleId ?? input.fuel?.vehicleId,
        amount: input.amount, expenseDate: new Date(input.expenseDate),
        periodYear: Number(input.expenseDate.slice(0, 4)), periodMonth: Number(input.expenseDate.slice(5, 7)), // trigger recomputes
        paymentMethod: input.paymentMethod, vendor: input.vendor, receiptNumber: input.receiptNumber,
        description: input.description, cashAdvanceId: input.cashAdvanceId, attachmentKey: input.attachmentKey,
        status: autoApprove ? 'APPROVED' : 'PENDING',
        approvedById: autoApprove ? user.id : null, approvedAt: autoApprove ? new Date() : null,
        recordedById: user.id, operationId: input.operationId,
      } as never,
    });
    if (input.fuel) {
      await tx.fuelLog.create({
        data: {
          expenseId: e.id, vehicleId: input.fuel.vehicleId, litres: input.fuel.litres, pricePerLitre: input.fuel.pricePerLitre,
          odometerKm: input.fuel.odometerKm, station: input.fuel.station, isFullTank: input.fuel.isFullTank ?? true, filledAt: new Date(input.fuel.filledAt),
        },
      });
      await tx.vehicle.update({ where: { id: input.fuel.vehicleId }, data: { currentOdometerKm: input.fuel.odometerKm } });
    }
    if (!autoApprove) {
      const approvers = await tx.user.findMany({ where: { status: 'ACTIVE', role: { permissions: { some: { permission: { code: P.EXPENSES_APPROVE } } } } }, select: { id: true } });
      for (const a of approvers) await notify(tx, a.id, 'EXPENSE_SUBMITTED', { expenseId: e.id, amount: input.amount });
    }
    await audit(tx, req, 'CREATE', 'expense', e.id, null, e);
    return e;
  }
}

export interface ExpenseSheetInput {
  expenseDate: string;
  paymentMethod: RecordExpenseInput['paymentMethod'];
  jobId?: string;
  vehicleId?: string;
  note?: string;
  operationId: string;
  lines: { categoryId: string; amount: string; description?: string; employeeId?: string }[];
}

/**
 * Fix 07 — the DAILY sheet (Labor, Packers, Supervisor, Driver, …, Fuel; Total): every filled line
 * becomes one expense, ALL in one transaction (all saved or none). Line i gets operationId
 * `<sheet operationId>:<i>`, so a retried sheet is recognised and not saved twice.
 */
export async function recordExpenseSheet(req: Request, input: ExpenseSheetInput) {
  const lines = input.lines.filter((l) => money(l.amount).gt(0));
  if (!lines.length) throw BadRequest('EMPTY_SHEET', 'Enter at least one amount');
  const firstOp = `${input.operationId}:0`;
  const already = await prisma.expense.findMany({ where: { operationId: { startsWith: `${input.operationId}:` } }, orderBy: { operationId: 'asc' } });
  if (already.length) return { replayed: true, expenses: already, total: toMoneyString(sum(already.map((e) => e.amount.toString()))) };
  // fuel for the job goes on the job's truck unless another truck is chosen
  const vehicleId = input.vehicleId ?? (input.jobId ? (await prisma.movingJob.findUnique({ where: { id: input.jobId }, select: { vehicleId: true } }))?.vehicleId ?? undefined : undefined);
  const inputs: RecordExpenseInput[] = lines.map((l, i) => ({
    categoryId: l.categoryId, amount: l.amount, expenseDate: input.expenseDate, paymentMethod: input.paymentMethod,
    jobId: input.jobId, employeeId: l.employeeId, vehicleId,
    description: [l.description, input.note].filter(Boolean).join(' · ') || undefined,
    operationId: i === 0 ? firstOp : `${input.operationId}:${i}`,
  }));
  const prepared: Prepared[] = [];
  for (const one of inputs) {
    const p = await prepareExpense(req, one);
    if (p.category.scope !== 'DAILY') throw BadRequest('NOT_DAILY', 'Only daily categories belong on the daily sheet');
    prepared.push(p);
  }
  const expenses = await financialTx(async (tx) => {
    const out = [];
    for (let i = 0; i < inputs.length; i++) out.push(await writeExpense(tx, req, inputs[i]!, prepared[i]!));
    return out;
  });
  return { replayed: false, expenses, total: toMoneyString(sum(lines.map((l) => l.amount))) };
}

export async function decideExpense(req: Request, expenseId: string, decision: 'APPROVED' | 'REJECTED', reason?: string) {
  return financialTx(async (tx) => {
    const e = await tx.expense.findUnique({ where: { id: expenseId } });
    if (!e) throw NotFound('Expense');
    if (e.status !== 'PENDING') throw Conflict('ALREADY_DECIDED', `Expense is ${e.status}`);
    if (e.recordedById === req.user!.id && req.user!.role !== 'ADMIN') throw Forbidden('You cannot approve your own expense');
    const updated = await tx.expense.update({
      where: { id: e.id },
      data: { status: decision, approvedById: req.user!.id, approvedAt: new Date(), rejectionReason: decision === 'REJECTED' ? reason : null },
    });
    await notify(tx, e.recordedById, decision === 'APPROVED' ? 'EXPENSE_APPROVED' : 'EXPENSE_REJECTED', { expenseId: e.id });
    await audit(tx, req, decision === 'APPROVED' ? 'APPROVE' : 'REJECT', 'expense', e.id, { status: e.status }, { status: decision, reason });
    return updated;
  });
}

/** Approved expenses are never edited: void + create a reversal row, then record the correct one. */
export async function voidExpense(req: Request, expenseId: string, reason: string) {
  return financialTx(async (tx) => {
    const e = await tx.expense.findUnique({ where: { id: expenseId } });
    if (!e || e.status !== 'APPROVED') throw Conflict('NOT_VOIDABLE', 'Only approved expenses can be voided');
    await tx.expense.update({ where: { id: e.id }, data: { status: 'VOIDED' } });
    await audit(tx, req, 'VOID', 'expense', e.id, e, { reason });
  });
}
