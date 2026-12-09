/**
 * Fix 05 (B) — Profit & Loss for ANY period (Day / Week / Month / Year, Ethiopian or Gregorian),
 * with the same lines as the monthly P&L screen and a chart of the last N periods.
 *
 * Rules (master prompt §7, unchanged):
 *   revenue  = completed jobs by Addis completion day (agreed + approved adjustments)
 *   cash     = payments − refunds received in the period (shown, never added to revenue)
 *   expenses = DAILY-scope expenses by their date
 *            + MONTHLY-scope expenses and salaries, which belong to a whole month: in Day/Week (and
 *              Ethiopian-month) views they are SPREAD EVENLY over the days of their Gregorian month,
 *              to the cent, so that the days of a month always add up exactly to that month.
 * For a Gregorian month or year the result equals the classic monthly P&L (tested).
 */
import { prisma } from '../../lib/prisma.js';
import { Decimal, money, toMoneyString } from '../../lib/money.js';
import { getSetting } from '../settings/settings.service.js';
import { pctChange } from './finance-calculator.js';
import { DEFAULT_SERIES, lastPeriods, periodContaining, periodInstants, shiftPeriod, ymd, type CalendarKind, type Granularity, type Period } from './report-period.js';

/** Split `amount` into `parts` cent-exact shares (remainder cents go to the first days). */
export function allocateEvenly(amount: string, parts: number): string[] {
  const cents = money(amount).times(100).toDecimalPlaces(0);
  const negative = cents.isNegative();
  const abs = cents.abs();
  const base = abs.div(parts).floor();
  const rem = abs.minus(base.times(parts)).toNumber();
  return Array.from({ length: parts }, (_, i) => {
    const c = base.plus(i < rem ? 1 : 0);
    return toMoneyString((negative ? c.negated() : c).div(100));
  });
}

const daysInMonth = (y: number, m: number) => new Date(Date.UTC(y, m, 0)).getUTCDate();
const pad = (n: number) => String(n).padStart(2, '0');

interface DayAmounts { revenue: Map<string, Decimal>; cash: Map<string, Decimal>; daily: Map<string, Decimal>; monthly: Map<string, Decimal>; salaries: Map<string, Decimal> }
const add = (m: Map<string, Decimal>, k: string, v: Decimal.Value) => m.set(k, (m.get(k) ?? new Decimal(0)).plus(v));

async function loadDays(from: Period, to: Period): Promise<{ days: DayAmounts; outstandingByDay: Map<string, Decimal> }> {
  const { start } = periodInstants(from);
  const { end } = periodInstants(to);
  const startDay = ymd(from.start), endDay = ymd(to.endExclusive);
  const basis = await getSetting<'ACCRUAL' | 'CASH'>('finance.salary_expense_basis', 'ACCRUAL');
  const [rev, cash, daily, monthly, salaries] = await Promise.all([
    prisma.$queryRaw<{ day: string; revenue: string; outstanding: string }[]>`
      SELECT completed_local_date::text AS day, SUM(revenue)::text AS revenue, SUM(outstanding)::text AS outstanding
      FROM v_job_financials WHERE status = 'COMPLETED' AND completed_at >= ${start} AND completed_at < ${end} GROUP BY 1`,
    prisma.$queryRaw<{ day: string; total: string }[]>`
      SELECT (received_at AT TIME ZONE 'Africa/Addis_Ababa')::date::text AS day, SUM(CASE WHEN type = 'REFUND' THEN -amount ELSE amount END)::text AS total
      FROM payments WHERE status = 'APPROVED' AND received_at >= ${start} AND received_at < ${end} GROUP BY 1`,
    prisma.$queryRaw<{ day: string; total: string }[]>`
      SELECT expense_date::text AS day, SUM(amount)::text AS total FROM v_expenses_effective
      WHERE scope = 'DAILY' AND expense_date >= ${startDay}::date AND expense_date < ${endDay}::date GROUP BY 1`,
    // whole months touching the range
    prisma.$queryRaw<{ y: number; m: number; total: string }[]>`
      SELECT period_year AS y, period_month AS m, SUM(amount)::text AS total FROM v_expenses_effective
      WHERE scope = 'MONTHLY' AND make_date(period_year, period_month, 1) >= date_trunc('month', ${startDay}::date) AND make_date(period_year, period_month, 1) < ${endDay}::date
      GROUP BY 1, 2`,
    basis === 'ACCRUAL'
      ? prisma.$queryRaw<{ y: number; m: number; total: string }[]>`
          SELECT period_year AS y, period_month AS m, SUM(gross_salary + allowances + pension_employer)::text AS total FROM salary_records
          WHERE make_date(period_year, period_month, 1) >= date_trunc('month', ${startDay}::date) AND make_date(period_year, period_month, 1) < ${endDay}::date
          GROUP BY 1, 2`
      : prisma.$queryRaw<{ y: number; m: number; total: string }[]>`
          SELECT EXTRACT(YEAR FROM (paid_at AT TIME ZONE 'Africa/Addis_Ababa'))::int AS y, EXTRACT(MONTH FROM (paid_at AT TIME ZONE 'Africa/Addis_Ababa'))::int AS m, SUM(amount)::text AS total
          FROM salary_payments WHERE paid_at >= ${start} AND paid_at < ${end} GROUP BY 1, 2`,
  ]);
  const days: DayAmounts = { revenue: new Map(), cash: new Map(), daily: new Map(), monthly: new Map(), salaries: new Map() };
  const outstandingByDay = new Map<string, Decimal>();
  for (const r of rev) { add(days.revenue, r.day, r.revenue); add(outstandingByDay, r.day, r.outstanding); }
  for (const r of cash) add(days.cash, r.day, r.total);
  for (const r of daily) add(days.daily, r.day, r.total);
  for (const [rows, target] of [[monthly, days.monthly], [salaries, days.salaries]] as const) {
    for (const r of rows) {
      const n = daysInMonth(r.y, r.m);
      allocateEvenly(r.total, n).forEach((share, i) => add(target, `${r.y}-${pad(r.m)}-${pad(i + 1)}`, share));
    }
  }
  return { days, outstandingByDay };
}

function sumPeriod(map: Map<string, Decimal>, p: Period): Decimal {
  let s = new Decimal(0);
  const a = ymd(p.start), b = ymd(p.endExclusive);
  for (const [k, v] of map) if (k >= a && k < b) s = s.plus(v);
  return s;
}

function statement(d: DayAmounts, outstanding: Map<string, Decimal>, p: Period) {
  const revenue = sumPeriod(d.revenue, p);
  const daily = sumPeriod(d.daily, p);
  const monthly = sumPeriod(d.monthly, p);
  const salaries = sumPeriod(d.salaries, p);
  const total = daily.plus(monthly).plus(salaries);
  const net = revenue.minus(total);
  return {
    recognisedRevenue: toMoneyString(revenue),
    cashReceived: toMoneyString(sumPeriod(d.cash, p)),
    outstanding: toMoneyString(sumPeriod(outstanding, p)), // still unpaid on jobs completed in this period
    dailyExpenses: toMoneyString(daily),
    monthlyExpenses: toMoneyString(monthly),
    salaries: toMoneyString(salaries),
    totalExpenses: toMoneyString(total),
    netProfit: toMoneyString(net),
    marginPct: revenue.isZero() ? null : net.div(revenue).times(100).toDecimalPlaces(1).toFixed(1),
    isLoss: net.isNegative(),
  };
}

export async function profitLossPeriod(input: { granularity: Granularity; calendar: CalendarKind; date: { year: number; month: number; day: number }; series?: number }) {
  const period = periodContaining(input.date, input.granularity, input.calendar);
  const bars = lastPeriods(period, Math.min(input.series ?? DEFAULT_SERIES[input.granularity], 24));
  const prev = shiftPeriod(period, -1);
  const first = bars[0]!.start < prev.start ? bars[0]! : prev;
  const { days, outstandingByDay } = await loadDays(first, period);
  const current = statement(days, outstandingByDay, period);
  const previous = statement(days, outstandingByDay, prev);
  // Monthly costs are spread over days when the period is not a whole Gregorian month/year.
  const allocated = !(period.calendar === 'GREGORIAN' && (period.granularity === 'MONTH' || period.granularity === 'YEAR'));
  return {
    period: { key: period.key, granularity: period.granularity, calendar: period.calendar, label: period.label, start: ymd(period.start), endExclusive: ymd(period.endExclusive) },
    statement: current,
    previous: { label: prev.label, netProfit: previous.netProfit, recognisedRevenue: previous.recognisedRevenue },
    netChangePct: pctChange(current.netProfit, previous.netProfit),
    monthlyCostsSpread: allocated && (money(current.monthlyExpenses).gt(0) || money(current.salaries).gt(0)),
    policy: 'Revenue is recognised on completion. Cash is shown separately. Monthly costs and salaries are spread evenly over the days of their month in day/week views.',
    series: bars.map((b) => {
      const s = statement(days, outstandingByDay, b);
      return { key: b.key, short: b.short, label: b.label, start: ymd(b.start), revenue: s.recognisedRevenue, expenses: s.totalExpenses, net: s.netProfit, selected: b.key === period.key };
    }),
  };
}
