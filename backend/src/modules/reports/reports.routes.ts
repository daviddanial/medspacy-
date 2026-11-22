import { Router } from 'express';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { requirePermission, requireAnyPermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { prisma } from '../../lib/prisma.js';
import { addisDayRange, addisMonthRange } from '../../lib/business-time.js';
import * as R from './reports.service.js';
import { buildFinanceReport } from './finance-report.service.js';
import { toExcel, toPdf, type TabularReport } from './export.service.js';

export const reportsRouter = Router();

/** Range presets resolved server-side in Addis time so every client agrees on "this month". */
const RangeQuery = z.object({
  preset: z.enum(['TODAY', 'YESTERDAY', 'THIS_WEEK', 'THIS_MONTH', 'LAST_MONTH', 'THIS_QUARTER', 'THIS_YEAR', 'ETHIOPIAN_FISCAL_YEAR', 'CUSTOM']).default('THIS_MONTH'),
  from: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(), // Addis local dates, inclusive
  to: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
  efy: z.coerce.number().int().optional(),
});

export function resolveRange(q: z.infer<typeof RangeQuery>, now = new Date()): R.Range {
  const local = new Date(now.getTime() + 3 * 3600_000);
  const y = local.getUTCFullYear(), m = local.getUTCMonth() + 1, d = local.getUTCDate();
  const day = (yy: number, mm: number, dd: number) => addisDayRange({ year: yy, month: mm, day: dd });
  switch (q.preset) {
    case 'TODAY': return day(y, m, d);
    case 'YESTERDAY': { const r = day(y, m, d); return { start: new Date(r.start.getTime() - 86400_000), end: r.start }; }
    case 'THIS_WEEK': { // Monday-start week
      const dow = (local.getUTCDay() + 6) % 7; const r = day(y, m, d);
      return { start: new Date(r.start.getTime() - dow * 86400_000), end: r.end };
    }
    case 'THIS_MONTH': return addisMonthRange(y, m);
    case 'LAST_MONTH': return m === 1 ? addisMonthRange(y - 1, 12) : addisMonthRange(y, m - 1);
    case 'THIS_QUARTER': { const qs = Math.floor((m - 1) / 3) * 3 + 1; return { start: addisMonthRange(y, qs).start, end: addisMonthRange(y, qs + 2).end }; }
    case 'THIS_YEAR': return { start: addisMonthRange(y, 1).start, end: addisMonthRange(y, 12).end };
    case 'ETHIOPIAN_FISCAL_YEAR': return R.fiscalYearRange(q.efy ?? (m > 7 || (m === 7 && d >= 8) ? y - 7 : y - 8) + 1);
    case 'CUSTOM': {
      if (!q.from || !q.to) throw new Error('from and to are required for CUSTOM');
      const [fy, fm, fd] = q.from.split('-').map(Number) as [number, number, number];
      const [ty, tm, td] = q.to.split('-').map(Number) as [number, number, number];
      return { start: day(fy, fm, fd).start, end: day(ty, tm, td).end };
    }
  }
}

const fin = requirePermission(P.FINANCE_REPORTS_READ);

reportsRouter.get('/profit-loss', fin, validate({ query: RangeQuery }), async (req, res, next) => {
  try { res.json(await R.profitAndLoss(resolveRange(req.query as never))); } catch (e) { next(e); }
});
reportsRouter.get('/profit-loss/year/:year', fin, validate({ params: z.object({ year: z.coerce.number().int() }), query: z.object({ calendar: z.enum(['GREGORIAN', 'ETHIOPIAN_FISCAL']).default('GREGORIAN') }) }), async (req, res, next) => {
  try { res.json(await R.profitAndLossYear(Number(req.params.year), (req.query as { calendar: 'GREGORIAN' | 'ETHIOPIAN_FISCAL' }).calendar)); } catch (e) { next(e); }
});
reportsRouter.get('/expenses/monthly/:year', fin, async (req, res, next) => {
  try { res.json(await R.monthlyExpenseMatrix(Number(req.params.year))); } catch (e) { next(e); }
});
reportsRouter.get('/expenses/daily', requireAnyPermission(P.FINANCE_REPORTS_READ, P.EXPENSES_READ_ALL), validate({ query: RangeQuery.extend({ jobId: z.string().uuid().optional() }) }), async (req, res, next) => {
  try { res.json(await R.dailyExpensesReport(resolveRange(req.query as never), (req.query as { jobId?: string }).jobId)); } catch (e) { next(e); }
});

/** Reports overview: cash income, expenses, category groups, 12-month trend and advances awaiting finalization. */
reportsRouter.get('/finance', fin, validate({
  query: z.object({
    month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/).optional(),
    groupBy: z.enum(['category', 'subcategory']).default('category'),
    finalization: z.enum(['ALL', 'FINALIZED', 'UNFINALIZED']).default('ALL'),
  }),
}), async (req, res, next) => {
  try {
    const q = req.query as { month?: string; groupBy: 'category' | 'subcategory'; finalization: 'ALL' | 'FINALIZED' | 'UNFINALIZED' };
    const local = new Date(Date.now() + 3 * 3600_000);
    const month = q.month ?? `${local.getUTCFullYear()}-${String(local.getUTCMonth() + 1).padStart(2, '0')}`;
    res.json(await buildFinanceReport(month, q.groupBy, q.finalization));
  } catch (e) { next(e); }
});
reportsRouter.get('/receivables/aging', fin, async (_req, res, next) => { try { res.json(await R.arAging()); } catch (e) { next(e); } });
reportsRouter.get('/cash-flow', fin, validate({ query: RangeQuery }), async (req, res, next) => { try { res.json(await R.cashFlow(resolveRange(req.query as never))); } catch (e) { next(e); } });
reportsRouter.get('/job-profitability', fin, validate({ query: RangeQuery }), async (req, res, next) => { try { res.json(await R.jobProfitability(resolveRange(req.query as never))); } catch (e) { next(e); } });
reportsRouter.get('/vehicles', requireAnyPermission(P.FINANCE_REPORTS_READ, P.OPS_REPORTS_READ), validate({ query: RangeQuery }), async (req, res, next) => { try { res.json(await R.vehicleReport(resolveRange(req.query as never))); } catch (e) { next(e); } });
reportsRouter.get('/employees', fin, validate({ query: RangeQuery }), async (req, res, next) => { try { res.json(await R.employeeReport(resolveRange(req.query as never))); } catch (e) { next(e); } });
reportsRouter.get('/lead-sources', requireAnyPermission(P.FINANCE_REPORTS_READ, P.OPS_REPORTS_READ), validate({ query: RangeQuery }), async (req, res, next) => { try { res.json(await R.leadSourceReport(resolveRange(req.query as never))); } catch (e) { next(e); } });
reportsRouter.get('/operations', requireAnyPermission(P.FINANCE_REPORTS_READ, P.OPS_REPORTS_READ), validate({ query: RangeQuery }), async (req, res, next) => { try { res.json(await R.operationsReport(resolveRange(req.query as never))); } catch (e) { next(e); } });
reportsRouter.get('/daily-closing', fin, validate({ query: RangeQuery }), async (req, res, next) => { try { res.json(await R.dailyClosing(resolveRange(req.query as never))); } catch (e) { next(e); } });

/** Export: every export is audited (financial data leaving the system). */
reportsRouter.get('/export/profit-loss', requirePermission(P.FINANCE_REPORTS_EXPORT),
  validate({ query: RangeQuery.extend({ format: z.enum(['pdf', 'xlsx']), locale: z.enum(['am', 'en']).default('en') }) }),
  async (req, res, next) => {
    try {
      const q = req.query as unknown as z.infer<typeof RangeQuery> & { format: 'pdf' | 'xlsx'; locale: 'am' | 'en' };
      const range = resolveRange(q);
      const pnl = await R.profitAndLoss(range);
      const report: TabularReport = {
        code: 'PROFIT_LOSS', titleEn: 'Profit & Loss Statement', titleAm: 'የትርፍ እና ኪሳራ መግለጫ',
        periodLabel: `${pnl.range.start} → ${pnl.range.endExclusive} (exclusive)`,
        columns: [{ key: 'category', headerEn: 'Category', headerAm: 'ምድብ', width: 30 }, { key: 'amount', headerEn: 'Amount', headerAm: 'መጠን', money: true }],
        rows: Object.entries(pnl.expenseByCategory).map(([category, amount]) => ({ category, amount })),
        totals: { amount: pnl.totalExpenses },
        summary: [
          { labelEn: 'Recognised revenue', labelAm: 'የተመዘገበ ገቢ', value: pnl.grossRevenue },
          { labelEn: 'Cash received', labelAm: 'የተሰበሰበ ጥሬ ገንዘብ', value: pnl.paymentsReceived },
          { labelEn: 'Outstanding (period jobs)', labelAm: 'ያልተከፈለ ቀሪ', value: pnl.outstandingOnPeriodJobs },
          { labelEn: 'Daily expenses', labelAm: 'የቀን ወጪዎች', value: pnl.dailyExpenses },
          { labelEn: 'Monthly expenses', labelAm: 'የወር ወጪዎች', value: pnl.monthlyExpenses },
          { labelEn: 'Salaries', labelAm: 'ደመወዝ', value: pnl.salaries },
          { labelEn: 'Net profit / loss', labelAm: 'የተጣራ ትርፍ / ኪሳራ', value: pnl.netProfit },
        ],
      };
      const buf = q.format === 'pdf' ? await toPdf(report, q.locale) : await toExcel(report, q.locale);
      await prisma.auditLog.create({ data: { actorId: req.user!.id, actorRole: req.user!.role, action: 'EXPORT', entityType: 'report', entityId: 'PROFIT_LOSS', after: { range: pnl.range, format: q.format } } });
      res.setHeader('Content-Type', q.format === 'pdf' ? 'application/pdf' : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      res.setHeader('Content-Disposition', `attachment; filename="profit-loss_${pnl.range.start}.${q.format}"`);
      res.send(buf);
    } catch (e) { next(e); }
  });
