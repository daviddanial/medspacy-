import { prisma } from '../../lib/prisma.js';
import { money, toMoneyString, Decimal } from '../../lib/money.js';
import { pctChange } from './finance-calculator.js';
import { DEFAULT_SERIES, lastPeriods, periodContaining, periodInstants, shiftPeriod, ymd, type CalendarKind, type Granularity, type Period } from './report-period.js';

/**
 * Fix 04 — one endpoint behind the Reports screen for every granularity.
 * INCOME = cash received (approved payments − refunds) by job service type;
 * EXPENSE = approved, non-reversed expenses by category + salaries paid (Fix 08). Days are Addis-local.
 * The chart series always carries BOTH income and expense per period.
 */
const SERVICE_LABEL: Record<string, string> = {
  LOCAL_MOVE: 'Local move', INTERCITY_MOVE: 'Intercity move', OFFICE_MOVE: 'Office move', PACKING_ONLY: 'Packing only',
  STORAGE: 'Storage', LABOR_ONLY: 'Labour only', NO_JOB_YET: 'Advance (no job yet)',
};

interface Row { day: string; code: string; label: string; total: string; n: number }

async function incomeRows(start: Date, end: Date): Promise<Row[]> {
  return prisma.$queryRaw<Row[]>`
    SELECT (p.received_at AT TIME ZONE 'Africa/Addis_Ababa')::date::text AS day,
           COALESCE(j.service_type, 'NO_JOB_YET') AS code, '' AS label,
           SUM(CASE WHEN p.type = 'REFUND' THEN -p.amount ELSE p.amount END)::text AS total, COUNT(*)::int AS n
    FROM payments p LEFT JOIN moving_jobs j ON j.id = p.job_id
    WHERE p.status = 'APPROVED' AND p.received_at >= ${start} AND p.received_at < ${end}
    GROUP BY 1, 2`;
}

async function expenseRows(start: Date, end: Date): Promise<Row[]> {
  const local = (d: Date) => new Date(d.getTime() + 3 * 3600_000).toISOString().slice(0, 10); // Addis calendar date
  return prisma.$queryRaw<Row[]>`
    SELECT x.expense_date::text AS day, x.category_code AS code, c.name_en AS label, SUM(x.amount)::text AS total, COUNT(*)::int AS n
    FROM v_expenses_effective x JOIN expense_categories c ON c.id = x.category_id
    WHERE x.expense_date >= ${local(start)}::date AND x.expense_date < ${local(end)}::date
    GROUP BY 1, 2, 3
    UNION ALL
    -- Fix 08: salaries paid are money out too (same as the Ledger), by Addis payment day
    SELECT (sp.paid_at AT TIME ZONE 'Africa/Addis_Ababa')::date::text, 'SALARY', 'Salaries', SUM(sp.amount)::text, COUNT(*)::int
    FROM salary_payments sp WHERE sp.paid_at >= ${start} AND sp.paid_at < ${end}
    GROUP BY 1`;
}

const inPeriod = (day: string, p: Period) => day >= ymd(p.start) && day < ymd(p.endExclusive);

export async function periodSummary(input: { granularity: Granularity; calendar: CalendarKind; date: { year: number; month: number; day: number }; kind: 'INCOME' | 'EXPENSE'; series?: number }) {
  const period = periodContaining(input.date, input.granularity, input.calendar);
  const bars = lastPeriods(period, Math.min(input.series ?? DEFAULT_SERIES[input.granularity], 24));
  const prev = shiftPeriod(period, -1);
  const from = periodInstants(bars[0]!.start < prev.start ? bars[0]! : prev).start;
  const to = periodInstants(period).end;
  const [inc, exp] = await Promise.all([incomeRows(from, to), expenseRows(from, to)]);

  const sumOf = (rows: Row[], p: Period) => rows.filter((r) => inPeriod(r.day, p)).reduce((a, r) => a.plus(money(r.total)), new Decimal(0));
  const rows = input.kind === 'INCOME' ? inc : exp;
  const current = rows.filter((r) => inPeriod(r.day, period));
  const total = current.reduce((a, r) => a.plus(money(r.total)), new Decimal(0));
  const byCode = new Map<string, { label: string; total: Decimal; count: number }>();
  for (const r of current) {
    const c = byCode.get(r.code) ?? { label: r.label || SERVICE_LABEL[r.code] || r.code, total: new Decimal(0), count: 0 };
    c.total = c.total.plus(money(r.total)); c.count += r.n;
    byCode.set(r.code, c);
  }
  const previousTotal = sumOf(rows, prev);
  return {
    period: { key: period.key, granularity: period.granularity, calendar: period.calendar, label: period.label, start: ymd(period.start), endExclusive: ymd(period.endExclusive) },
    previous: { key: prev.key, label: prev.label, total: toMoneyString(previousTotal) },
    next: (() => { const n = shiftPeriod(period, 1); return { key: n.key, label: n.label, start: ymd(n.start) }; })(),
    kind: input.kind,
    total: toMoneyString(total),
    count: current.reduce((a, r) => a + r.n, 0),
    changePct: pctChange(toMoneyString(total), toMoneyString(previousTotal)),
    byCategory: [...byCode.entries()]
      .map(([code, c]) => ({ code, label: c.label, total: toMoneyString(c.total), count: c.count, share: total.isZero() ? 0 : Number(c.total.div(total).times(100).toFixed(1)) }))
      .sort((a, b) => Number(b.total) - Number(a.total)),
    series: bars.map((b) => ({
      key: b.key, short: b.short, label: b.label, start: ymd(b.start),
      income: toMoneyString(sumOf(inc, b)), expense: toMoneyString(sumOf(exp, b)),
      selected: b.key === period.key,
    })),
  };
}
