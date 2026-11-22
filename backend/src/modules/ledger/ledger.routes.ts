import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma.js';
import { validate } from '../../middleware/validate.js';
import { requireAnyPermission, can } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { addisMonthRange, addisToday, dualDate } from '../../lib/business-time.js';
import { money, toMoneyString } from '../../lib/money.js';

export const ledgerRouter = Router();

/**
 * One read model over the two existing money tables:
 *  - income  = approved customer payments (cash received, not revenue)
 *  - expense = approved expense ledger rows
 * There is deliberately no separate ledger table: payments and expenses remain the source of truth.
 */
const Query = z.object({
  from: z.string().datetime().optional(),
  to: z.string().datetime().optional(),
  finalization: z.enum(['ALL', 'FINALIZED', 'UNFINALIZED']).default('ALL'),
  limit: z.coerce.number().int().min(1).max(500).default(200),
});

ledgerRouter.get('/', requireAnyPermission(P.FINANCE_REPORTS_READ, P.PAYMENTS_READ, P.EXPENSES_READ_ALL), validate({ query: Query }), async (req, res, next) => {
  try {
    const q = req.query as unknown as z.infer<typeof Query>;
    let start: Date;
    let end: Date;
    if (q.from || q.to) {
      start = q.from ? new Date(q.from) : new Date(0);
      end = q.to ? new Date(q.to) : new Date();
    } else {
      const today = addisToday();
      const r = addisMonthRange(today.year, today.month);
      start = r.start;
      end = r.end;
    }

    const [payments, expenses] = await Promise.all([
      prisma.payment.findMany({
        where: { status: 'APPROVED', receivedAt: { gte: start, lt: end } },
        orderBy: { receivedAt: 'desc' },
        take: q.limit,
        include: {
          customer: { select: { id: true, fullName: true, primaryPhone: true } },
          job: { select: { id: true, number: true, status: true, completionApprovedAt: true } },
          appointment: { select: { id: true, number: true, status: true } },
        },
      }),
      prisma.expense.findMany({
        where: { status: 'APPROVED', expenseDate: { gte: start, lt: end } },
        orderBy: { expenseDate: 'desc' },
        take: q.limit,
        include: {
          category: { select: { code: true, nameEn: true, nameAm: true, scope: true, kind: true } },
          job: { select: { id: true, number: true } },
        },
      }),
    ]);

    const income = payments
      .map((p) => {
        const finalized = p.job?.status === 'COMPLETED' && p.job.completionApprovedAt != null;
        return {
          id: p.id, kind: 'INCOME' as const, date: p.receivedAt, amount: toMoneyString(p.amount),
          type: p.type, method: p.method, reference: p.transactionRef, status: p.status,
          customerName: p.customer.fullName, customerPhone: p.customer.primaryPhone,
          jobId: p.job?.id ?? null, jobNumber: p.job?.number ?? p.appointment?.number ?? null,
          jobStatus: p.job?.status ?? p.appointment?.status ?? null, finalized,
          notes: p.notes, canReverse: can(req.user!, P.PAYMENTS_REVERSE),
        };
      })
      .filter((p) => q.finalization === 'ALL' || (q.finalization === 'FINALIZED' ? p.finalized : !p.finalized));

    const expense = expenses.map((e) => ({
      id: e.id, kind: 'EXPENSE' as const, date: e.expenseDate, amount: toMoneyString(e.amount),
      categoryCode: e.category.code, categoryName: e.category.nameEn, categoryNameAm: e.category.nameAm,
      scope: e.category.scope, expenseKind: e.category.kind, status: e.status,
      jobId: e.job?.id ?? null, jobNumber: e.job?.number ?? null,
      vendor: e.vendor, description: e.description, receiptNumber: e.receiptNumber,
      canVoid: can(req.user!, P.EXPENSES_APPROVE),
    }));

    const incomeTotal = income.reduce((sum, p) => sum.plus(money(p.amount)), money(0));
    const expenseTotal = expense.reduce((sum, e) => sum.plus(money(e.amount)), money(0));
    const advancesUnfinalized = payments
      .filter((p) => (p.type === 'ADVANCE' || p.type === 'PARTIAL') && !(p.job?.status === 'COMPLETED' && p.job.completionApprovedAt != null))
      .reduce((sum, p) => sum.plus(money(p.amount)), money(0));

    res.json({
      range: { from: start.toISOString(), to: end.toISOString(), label: dualDate(start) },
      summary: {
        income: toMoneyString(incomeTotal), expense: toMoneyString(expenseTotal), net: toMoneyString(incomeTotal.minus(expenseTotal)),
        incomeCount: income.length, expenseCount: expense.length,
        advancesUnfinalized: toMoneyString(advancesUnfinalized),
      },
      capabilities: {
        canRecordIncome: can(req.user!, P.PAYMENTS_RECORD),
        canRecordExpense: can(req.user!, P.EXPENSES_RECORD_ANY),
        canReversePayment: can(req.user!, P.PAYMENTS_REVERSE),
        canVoidExpense: can(req.user!, P.EXPENSES_APPROVE),
      },
      income,
      expenses: expense,
    });
  } catch (e) { next(e); }
});
