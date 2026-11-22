import type { Request } from 'express';
import { financialTx, prisma } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { BadRequest, Conflict, Forbidden, NotFound } from '../../lib/errors.js';
import { money } from '../../lib/money.js';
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
export async function recordExpense(req: Request, input: RecordExpenseInput) {
  const user = req.user!;
  const category = await prisma.expenseCategory.findUnique({ where: { id: input.categoryId } });
  if (!category || !category.isActive) throw NotFound('Expense category');

  if (!can(user, P.EXPENSES_RECORD_ANY)) {
    // Supervisors: DAILY scope, own assigned job only.
    if (!can(user, P.EXPENSES_RECORD_JOB) || category.scope !== 'DAILY' || !input.jobId) throw Forbidden();
    await assertJobAccess(user, input.jobId);
  }
  if (category.kind === 'FUEL' && !input.fuel) throw BadRequest('FUEL_DETAILS_REQUIRED', 'Litres, price and odometer are required for fuel');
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

  return financialTx(async (tx) => {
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
  });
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
