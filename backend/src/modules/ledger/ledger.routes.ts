import { Router } from 'express';
import { z } from 'zod';
import { Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma.js';
import { validate } from '../../middleware/validate.js';
import { requireAnyPermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { addisMonthRange } from '../../lib/business-time.js';
import { money, toMoneyString, Decimal } from '../../lib/money.js';

/**
 * Fix 05 (C) — server side of the Ledger screen. CASH view of one Gregorian month:
 *   income  = customer payments received (refunds negative)
 *   expense = approved, non-reversed expenses by expense date
 *           + salary payments by payment date (Fix 07: salaries are cash out too)
 * Profit lives in the P&L report, never here.
 * Fix 07: every row says how many receipt photos it has and what it is (ownerType + id) so the app
 * can add photos; expenses can be filtered by scope (daily / monthly / salary).
 */
export const ledgerRouter = Router();
const Month = z.object({ year: z.coerce.number().int().min(2000).max(2200), month: z.coerce.number().int().min(1).max(12) });
const guard = requireAnyPermission(P.FINANCE_REPORTS_READ, P.DASHBOARD_FINANCE);
const pad = (n: number) => String(n).padStart(2, '0');
const addisDay = (d: Date) => new Date(d.getTime() + 3 * 3600_000).toISOString().slice(0, 10);

async function receiptCounts(ownerType: 'PAYMENT' | 'EXPENSE' | 'SALARY_PAYMENT', ids: string[]) {
  if (!ids.length) return new Map<string, number>();
  const rows = await prisma.receiptImage.groupBy({ by: ['ownerId'], where: { ownerType, ownerId: { in: ids }, removedAt: null }, _count: { _all: true } });
  return new Map(rows.map((r) => [r.ownerId, r._count._all]));
}

ledgerRouter.get('/month', guard, validate({ query: Month }), async (req, res, next) => {
  try {
    const { year, month } = req.query as unknown as z.infer<typeof Month>;
    const { start, end } = addisMonthRange(year, month);
    const next_ = month === 12 ? `${year + 1}-01-01` : `${year}-${pad(month + 1)}-01`;
    const [inc] = await prisma.$queryRaw<{ total: string; n: number }[]>`
      SELECT COALESCE(SUM(CASE WHEN type = 'REFUND' THEN -amount ELSE amount END), 0)::text AS total, COUNT(*)::int AS n
      FROM payments WHERE status = 'APPROVED' AND received_at >= ${start} AND received_at < ${end}`;
    const [exp] = await prisma.$queryRaw<{ total: string; n: number }[]>`
      SELECT COALESCE(SUM(amount), 0)::text AS total, COUNT(*)::int AS n FROM v_expenses_effective
      WHERE expense_date >= ${`${year}-${pad(month)}-01`}::date AND expense_date < ${next_}::date`;
    const [sal] = await prisma.$queryRaw<{ total: string; n: number }[]>`
      SELECT COALESCE(SUM(amount), 0)::text AS total, COUNT(*)::int AS n FROM salary_payments WHERE paid_at >= ${start} AND paid_at < ${end}`;
    const cashIn = money(inc!.total), cashOut = money(exp!.total).plus(money(sal!.total));
    res.json({ year, month, cashIn: toMoneyString(cashIn), cashOut: toMoneyString(cashOut), net: toMoneyString(cashIn.minus(cashOut)), incomeCount: inc!.n, expenseCount: exp!.n + sal!.n, salariesPaid: toMoneyString(money(sal!.total)) });
  } catch (e) { next(e); }
});

ledgerRouter.get('/entries', guard, validate({ query: Month.extend({ kind: z.enum(['income', 'expense']), scope: z.enum(['daily', 'monthly', 'salary']).optional() }) }), async (req, res, next) => {
  try {
    const { year, month, kind, scope } = req.query as unknown as z.infer<typeof Month> & { kind: 'income' | 'expense'; scope?: 'daily' | 'monthly' | 'salary' };
    const { start, end } = addisMonthRange(year, month);
    if (kind === 'income') {
      const rows = await prisma.payment.findMany({
        where: { status: { in: ['APPROVED', 'VOIDED'] }, receivedAt: { gte: start, lt: end } },
        include: { customer: { select: { fullName: true } }, job: { select: { number: true } }, appointment: { select: { number: true } } },
        orderBy: { receivedAt: 'desc' }, take: 500,
      });
      const photos = await receiptCounts('PAYMENT', rows.map((p) => p.id));
      return res.json(rows.map((p) => ({
        id: p.id, kind: 'income', ownerType: 'PAYMENT', scope: null, title: p.customer.fullName, date: addisDay(p.receivedAt),
        amount: toMoneyString(p.type === 'REFUND' ? money(p.amount).negated() : money(p.amount)), jobNumber: p.job?.number ?? p.appointment?.number ?? null,
        type: p.type, method: p.method, note: p.status === 'VOIDED' ? 'reversed' : p.notes, finalized: p.status === 'APPROVED', receipts: photos.get(p.id) ?? 0,
      })));
    }
    const out: { sortKey: string; row: Record<string, unknown> }[] = [];
    if (scope !== 'salary') {
      const rows = await prisma.expense.findMany({
        where: {
          expenseDate: { gte: new Date(`${year}-${pad(month)}-01`), lt: new Date(month === 12 ? `${year + 1}-01-01` : `${year}-${pad(month + 1)}-01`) },
          status: { in: ['APPROVED', 'PENDING'] }, reversalOfId: null,
          ...(scope ? { scope: scope === 'daily' ? 'DAILY' : 'MONTHLY' } : {}),
        },
        include: { category: { select: { nameEn: true, code: true } }, job: { select: { number: true } } },
        orderBy: { expenseDate: 'desc' }, take: 500,
      });
      const photos = await receiptCounts('EXPENSE', rows.map((e) => e.id));
      for (const e of rows) {
        out.push({ sortKey: e.expenseDate.toISOString(), row: {
          id: e.id, kind: 'expense', ownerType: 'EXPENSE', scope: e.scope, categoryCode: e.category.code, title: e.category.nameEn, date: e.expenseDate.toISOString().slice(0, 10),
          amount: toMoneyString(new Decimal(e.amount.toString())), jobNumber: e.job?.number ?? null, type: null, method: e.paymentMethod,
          note: e.status === 'PENDING' ? `awaiting approval${e.description ? ` · ${e.description}` : ''}` : e.description, finalized: e.status === 'APPROVED', receipts: photos.get(e.id) ?? 0,
        } });
      }
    }
    if (!scope || scope === 'salary' || scope === 'monthly') {
      const sal = await prisma.$queryRaw<{ id: string; paid_at: Date; amount: string; method: string; reference: string | null; full_name: string; period: string }[]>(Prisma.sql`
        SELECT sp.id::text, sp.paid_at, sp.amount::text, sp.method::text, sp.reference, e.full_name, (sr.period_year || '-' || lpad(sr.period_month::text, 2, '0')) AS period
        FROM salary_payments sp JOIN salary_records sr ON sr.id = sp.salary_record_id JOIN employees e ON e.id = sr.employee_id
        WHERE sp.paid_at >= ${start} AND sp.paid_at < ${end} ORDER BY sp.paid_at DESC LIMIT 500`);
      const photos = await receiptCounts('SALARY_PAYMENT', sal.map((s) => s.id));
      for (const s of sal) {
        out.push({ sortKey: s.paid_at.toISOString(), row: {
          id: s.id, kind: 'expense', ownerType: 'SALARY_PAYMENT', scope: 'SALARY', categoryCode: 'SALARY', title: `Salary · ${s.full_name}`, date: addisDay(s.paid_at),
          amount: toMoneyString(money(s.amount)), jobNumber: null, type: null, method: s.method, note: `for ${s.period}${s.reference ? ` · ${s.reference}` : ''}`, finalized: true, receipts: photos.get(s.id) ?? 0,
        } });
      }
    }
    out.sort((a, b) => b.sortKey.localeCompare(a.sortKey));
    res.json(out.map((x) => x.row));
  } catch (e) { next(e); }
});
