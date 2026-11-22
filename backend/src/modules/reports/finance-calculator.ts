/**
 * PURE financial math. No DB access — fed by reports.service.ts, unit-tested in isolation.
 *
 * Recognition policy (setting finance.revenue_recognition = ON_COMPLETION):
 *   Revenue of a job = agreed price + approved adjustments, recognised in the Addis-local
 *   month of completed_at. Cash (advances, partials, finals, refunds) is tracked SEPARATELY
 *   and never added to revenue => an advance can never be counted twice.
 *
 *   Net Profit = Recognised Revenue − (Approved Daily Expenses + Approved Monthly Expenses + Salary Cost)
 *   Salary cost = gross + allowances + employer pension, by salary month (ACCRUAL) or by payment date (CASH).
 *   Bonuses live in the expense ledger (DAILY scope, kind BONUS) — never in salary.
 *   Material consumption is NOT an expense here (the purchase already is).
 */
import { Decimal, money, sum, toMoneyString, type MoneyLike } from '../../lib/money.js';

export interface JobRevenueRow { jobId: string; revenue: MoneyLike; cashReceived: MoneyLike; advanceReceived: MoneyLike }
export interface ExpenseRow { scope: 'DAILY' | 'MONTHLY'; kind: string; categoryCode: string; amount: MoneyLike }
export interface SalaryRow { grossSalary: MoneyLike; allowances: MoneyLike; pensionEmployer: MoneyLike; amountPaid: MoneyLike }
export interface PaymentRow { type: 'ADVANCE' | 'PARTIAL' | 'FINAL' | 'REFUND'; amount: MoneyLike; method: string }

export interface ProfitAndLoss {
  grossRevenue: string;
  jobsCompleted: number;
  averageJobValue: string;
  paymentsReceived: string; // cash in during the period (all jobs)
  advancePayments: string;
  refunds: string;
  outstandingOnPeriodJobs: string; // revenue of period jobs not yet collected
  dailyExpenses: string;
  monthlyExpenses: string;
  bonuses: string;
  fuel: string;
  salaries: string;
  totalExpenses: string;
  netProfit: string;
  netMarginPct: string | null;
  isLoss: boolean;
  expenseByCategory: Record<string, string>;
  cashByMethod: Record<string, string>;
}

export function computeProfitAndLoss(input: {
  completedJobs: JobRevenueRow[];
  expenses: ExpenseRow[];
  salaries: SalaryRow[];
  periodPayments: PaymentRow[];
}): ProfitAndLoss {
  const revenue = sum(input.completedJobs.map((j) => j.revenue));
  const collectedOnPeriodJobs = sum(input.completedJobs.map((j) => j.cashReceived));
  const outstanding = Decimal.max(revenue.minus(collectedOnPeriodJobs), 0);

  const daily = sum(input.expenses.filter((e) => e.scope === 'DAILY').map((e) => e.amount));
  const monthly = sum(input.expenses.filter((e) => e.scope === 'MONTHLY').map((e) => e.amount));
  const bonuses = sum(input.expenses.filter((e) => e.kind === 'BONUS').map((e) => e.amount));
  const fuel = sum(input.expenses.filter((e) => e.kind === 'FUEL').map((e) => e.amount));
  const salaries = sum(input.salaries.map((s) => money(s.grossSalary).plus(money(s.allowances)).plus(money(s.pensionEmployer))));

  const totalExpenses = daily.plus(monthly).plus(salaries);
  const net = revenue.minus(totalExpenses);

  const byCat: Record<string, Decimal> = {};
  for (const e of input.expenses) byCat[e.categoryCode] = (byCat[e.categoryCode] ?? new Decimal(0)).plus(money(e.amount));
  if (!salaries.isZero()) byCat.SALARIES = salaries;

  const signed = (p: PaymentRow) => (p.type === 'REFUND' ? money(p.amount).negated() : money(p.amount));
  const byMethod: Record<string, Decimal> = {};
  for (const p of input.periodPayments) byMethod[p.method] = (byMethod[p.method] ?? new Decimal(0)).plus(signed(p));

  const n = input.completedJobs.length;
  return {
    grossRevenue: toMoneyString(revenue),
    jobsCompleted: n,
    averageJobValue: toMoneyString(n ? revenue.div(n) : new Decimal(0)),
    paymentsReceived: toMoneyString(sum(input.periodPayments.map(signed))),
    advancePayments: toMoneyString(sum(input.periodPayments.filter((p) => p.type === 'ADVANCE').map((p) => p.amount))),
    refunds: toMoneyString(sum(input.periodPayments.filter((p) => p.type === 'REFUND').map((p) => p.amount))),
    outstandingOnPeriodJobs: toMoneyString(outstanding),
    dailyExpenses: toMoneyString(daily),
    monthlyExpenses: toMoneyString(monthly),
    bonuses: toMoneyString(bonuses),
    fuel: toMoneyString(fuel),
    salaries: toMoneyString(salaries),
    totalExpenses: toMoneyString(totalExpenses),
    netProfit: toMoneyString(net),
    netMarginPct: revenue.isZero() ? null : net.div(revenue).times(100).toDecimalPlaces(1).toFixed(1),
    isLoss: net.isNegative(),
    expenseByCategory: Object.fromEntries(Object.entries(byCat).map(([k, v]) => [k, toMoneyString(v)])),
    cashByMethod: Object.fromEntries(Object.entries(byMethod).map(([k, v]) => [k, toMoneyString(v)])),
  };
}

/** Job balance: Outstanding = (agreed + adjustments) − (payments − refunds). */
export function jobBalance(agreed: MoneyLike, adjustments: MoneyLike, payments: PaymentRow[]) {
  const total = money(agreed).plus(money(adjustments));
  const paid = sum(payments.map((p) => (p.type === 'REFUND' ? money(p.amount).negated() : money(p.amount))));
  const outstanding = total.minus(paid);
  return {
    total: toMoneyString(total),
    paid: toMoneyString(paid),
    outstanding: toMoneyString(outstanding),
    status: paid.isZero() || paid.isNegative() ? 'UNPAID' : outstanding.lte(0) ? (outstanding.isNegative() ? 'OVERPAID' : 'PAID') : 'PARTIAL',
  } as const;
}

/** Salary status from net payable vs paid. */
export function salaryStatus(netPayable: MoneyLike, paid: MoneyLike): 'UNPAID' | 'PARTIALLY_PAID' | 'PAID' {
  const p = money(paid);
  if (p.isZero()) return 'UNPAID';
  return p.gte(money(netPayable)) ? 'PAID' : 'PARTIALLY_PAID';
}

/** Month-over-month / year-over-year change, as a percentage string (null when base is 0). */
export function pctChange(current: MoneyLike, previous: MoneyLike): string | null {
  const prev = money(previous);
  if (prev.isZero()) return null;
  return money(current).minus(prev).div(prev.abs()).times(100).toDecimalPlaces(1).toFixed(1);
}

/** VAT-inclusive split for invoices (Ethiopia standard VAT 15%, configurable). */
export function splitVat(totalInclusive: MoneyLike, rate: MoneyLike) {
  const t = money(totalInclusive);
  const base = t.div(money(1).plus(money(rate))).toDecimalPlaces(2);
  return { base: toMoneyString(base), vat: toMoneyString(t.minus(base)), total: toMoneyString(t) };
}
