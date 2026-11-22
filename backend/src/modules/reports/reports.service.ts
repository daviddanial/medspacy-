import { prisma } from '../../lib/prisma.js';
import { addisMonthRange } from '../../lib/business-time.js';
import { ethiopianFiscalYearRange, toGregorian } from '../../lib/ethiopian-calendar.js';
import { getSetting } from '../settings/settings.service.js';
import { computeProfitAndLoss, pctChange, type ExpenseRow, type JobRevenueRow, type PaymentRow, type SalaryRow } from './finance-calculator.js';

/** All report ranges are half-open [start, end) UTC instants derived from Addis-local dates. */
export interface Range { start: Date; end: Date }

const OFFSET = 3 * 3600_000;
const localDate = (d: Date) => new Date(d.getTime() + OFFSET).toISOString().slice(0, 10);

// ---------------------------------------------------------------------------
// Profit & Loss
// ---------------------------------------------------------------------------
export async function profitAndLoss(range: Range) {
  const startDate = localDate(range.start);
  const endDate = localDate(range.end); // exclusive

  const completedJobs = await prisma.$queryRaw<JobRevenueRow[]>`
    SELECT job_id AS "jobId", revenue::text AS revenue, cash_received::text AS "cashReceived", advance_received::text AS "advanceReceived"
    FROM v_job_financials
    WHERE status = 'COMPLETED' AND completed_at >= ${range.start} AND completed_at < ${range.end}`;

  const expenses = await prisma.$queryRaw<ExpenseRow[]>`
    SELECT scope::text AS scope, kind::text AS kind, category_code AS "categoryCode", amount::text AS amount
    FROM v_expenses_effective
    WHERE expense_date >= ${startDate}::date AND expense_date < ${endDate}::date`;

  const basis = await getSetting<'ACCRUAL' | 'CASH'>('finance.salary_expense_basis', 'ACCRUAL');
  const salaries = basis === 'ACCRUAL'
    ? await prisma.$queryRaw<SalaryRow[]>`
        SELECT gross_salary::text AS "grossSalary", allowances::text, pension_employer::text AS "pensionEmployer", amount_paid::text AS "amountPaid"
        FROM salary_records
        WHERE make_date(period_year, period_month, 1) >= date_trunc('month', ${startDate}::date)
          AND make_date(period_year, period_month, 1) <  ${endDate}::date`
    : await prisma.$queryRaw<SalaryRow[]>`
        SELECT sp.amount::text AS "grossSalary", '0' AS allowances, '0' AS "pensionEmployer", sp.amount::text AS "amountPaid"
        FROM salary_payments sp WHERE sp.paid_at >= ${range.start} AND sp.paid_at < ${range.end}`;

  const periodPayments = await prisma.$queryRaw<PaymentRow[]>`
    SELECT type::text AS type, amount::text AS amount, method::text AS method
    FROM payments WHERE status = 'APPROVED' AND received_at >= ${range.start} AND received_at < ${range.end}`;

  return {
    range: { start: startDate, endExclusive: endDate },
    policy: { revenueRecognition: 'ON_COMPLETION', salaryBasis: basis },
    ...computeProfitAndLoss({ completedJobs, expenses, salaries, periodPayments }),
  };
}

/** The wireframe's "Profit & Loss Monthly": 12 rows, each with dynamic per-job income lines. */
export async function profitAndLossYear(year: number, calendar: 'GREGORIAN' | 'ETHIOPIAN_FISCAL' = 'GREGORIAN') {
  const months: { label: string; range: Range }[] = [];
  if (calendar === 'GREGORIAN') {
    for (let m = 1; m <= 12; m++) months.push({ label: `${year}-${String(m).padStart(2, '0')}`, range: addisMonthRange(year, m) });
  } else {
    // Ethiopian fiscal year: Hamle (11), Nehase (12), [Pagume folded into Nehase], Meskerem (1) ... Sene (10)
    const order = [11, 12, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
    for (const em of order) {
      const ey = em >= 11 ? year - 1 : year;
      const startG = toGregorian({ year: ey, month: em, day: 1 });
      const endEM = em === 12 ? 1 : em + 1; // Nehase -> Meskerem (absorbs Pagume)
      const endEY = em === 12 ? ey + 1 : ey;
      const endG = toGregorian({ year: endEY, month: endEM, day: 1 });
      months.push({
        label: `${ey}-${String(em).padStart(2, '0')} E.C.`,
        range: { start: new Date(Date.UTC(startG.year, startG.month - 1, startG.day) - OFFSET), end: new Date(Date.UTC(endG.year, endG.month - 1, endG.day) - OFFSET) },
      });
    }
  }

  const rows = [];
  let prevNet: string | null = null;
  for (const m of months) {
    const pnl = await profitAndLoss(m.range);
    const incomeLines = await prisma.$queryRaw<{ job_id: string; number: string; customer: string; completed_at: Date; revenue: string; cash_received: string; outstanding: string }[]>`
      SELECT f.job_id, f.number, c.full_name AS customer, f.completed_at, f.revenue::text, f.cash_received::text, f.outstanding::text
      FROM v_job_financials f JOIN customers c ON c.id = f.customer_id
      WHERE f.status = 'COMPLETED' AND f.completed_at >= ${m.range.start} AND f.completed_at < ${m.range.end}
      ORDER BY f.completed_at`;
    rows.push({ month: m.label, ...pnl, momChangePct: prevNet === null ? null : pctChange(pnl.netProfit, prevNet), incomeLines });
    prevNet = pnl.netProfit;
  }
  return { year, calendar, months: rows };
}

export const fiscalYearRange = (efy: number): Range => {
  const r = ethiopianFiscalYearRange(efy);
  const s = r.start, e = r.endInclusive;
  return { start: new Date(Date.UTC(s.year, s.month - 1, s.day) - OFFSET), end: new Date(Date.UTC(e.year, e.month - 1, e.day + 1) - OFFSET) };
};

// ---------------------------------------------------------------------------
// Expenses
// ---------------------------------------------------------------------------
/** Monthly expense wireframe: 12 months × configurable categories matrix, from actual rows. */
export async function monthlyExpenseMatrix(year: number) {
  const rows = await prisma.$queryRaw<{ month: number; code: string; name_en: string; name_am: string; total: string; count: number }[]>`
    SELECT e.period_month AS month, c.code, c.name_en, c.name_am, SUM(e.amount)::text AS total, COUNT(*)::int AS count
    FROM v_expenses_effective e JOIN expense_categories c ON c.id = e.category_id
    WHERE e.scope = 'MONTHLY' AND e.period_year = ${year}
    GROUP BY e.period_month, c.code, c.name_en, c.name_am, c.sort_order
    ORDER BY e.period_month, c.sort_order`;
  const salaries = await prisma.$queryRaw<{ month: number; total: string; paid: string }[]>`
    SELECT period_month AS month, SUM(gross_salary + allowances + pension_employer)::text AS total, SUM(amount_paid)::text AS paid
    FROM salary_records WHERE period_year = ${year} GROUP BY period_month`;
  return { year, rows, salaries };
}

/** Daily expenses for a day/range grouped by job, with per-employee bonus attribution. */
export async function dailyExpensesReport(range: Range, jobId?: string) {
  return prisma.$queryRaw<unknown[]>`
    SELECT e.expense_date, j.number AS job_number, cu.full_name AS customer, c.code AS category, c.name_en, c.name_am,
           emp.full_name AS employee, e.amount::text, e.payment_method, e.status, e.number AS expense_number, u.username AS recorded_by
    FROM expenses e
    JOIN expense_categories c ON c.id = e.category_id
    LEFT JOIN moving_jobs j ON j.id = e.job_id
    LEFT JOIN customers cu ON cu.id = j.customer_id
    LEFT JOIN employees emp ON emp.id = e.employee_id
    JOIN users u ON u.id = e.recorded_by_id
    WHERE e.scope = 'DAILY'
      AND e.expense_date >= ${localDate(range.start)}::date AND e.expense_date < ${localDate(range.end)}::date
      AND (${jobId ?? null}::uuid IS NULL OR e.job_id = ${jobId ?? null}::uuid)
    ORDER BY e.expense_date DESC, j.number, c.sort_order`;
}

// ---------------------------------------------------------------------------
// Receivables, cash flow, profitability
// ---------------------------------------------------------------------------
export async function arAging() {
  const rows = await prisma.$queryRaw<{ bucket: string; number: string; customer_name: string; primary_phone: string; outstanding: string; days_outstanding: number }[]>`
    SELECT bucket, number, customer_name, primary_phone, outstanding::text, days_outstanding FROM v_ar_aging ORDER BY days_outstanding DESC`;
  const totals = await prisma.$queryRaw<{ bucket: string; total: string; count: number }[]>`
    SELECT bucket, SUM(outstanding)::text AS total, COUNT(*)::int AS count FROM v_ar_aging GROUP BY bucket`;
  return { totals, rows };
}

/** Cash basis view: what physically came in and went out (by method) — NOT profit. */
export async function cashFlow(range: Range) {
  const [cashIn, expensesOut, salaryOut] = await Promise.all([
    prisma.$queryRaw<{ day: string; method: string; amount: string }[]>`
      SELECT (received_at AT TIME ZONE 'Africa/Addis_Ababa')::date::text AS day, method::text,
             SUM(CASE WHEN type = 'REFUND' THEN -amount ELSE amount END)::text AS amount
      FROM payments WHERE status = 'APPROVED' AND received_at >= ${range.start} AND received_at < ${range.end}
      GROUP BY 1, 2 ORDER BY 1`,
    prisma.$queryRaw<{ day: string; method: string; amount: string }[]>`
      SELECT expense_date::text AS day, payment_method::text AS method, SUM(amount)::text AS amount
      FROM v_expenses_effective WHERE expense_date >= ${localDate(range.start)}::date AND expense_date < ${localDate(range.end)}::date
      GROUP BY 1, 2 ORDER BY 1`,
    prisma.$queryRaw<{ day: string; method: string; amount: string }[]>`
      SELECT (paid_at AT TIME ZONE 'Africa/Addis_Ababa')::date::text AS day, method::text, SUM(amount)::text AS amount
      FROM salary_payments WHERE paid_at >= ${range.start} AND paid_at < ${range.end} GROUP BY 1, 2 ORDER BY 1`,
  ]);
  return { cashIn, expensesOut, salaryOut };
}

export async function jobProfitability(range: Range) {
  return prisma.$queryRaw<unknown[]>`
    SELECT p.number, c.full_name AS customer, j.service_type, p.revenue::text, p.direct_expenses::text, p.materials_cost::text,
           p.contribution_margin::text,
           CASE WHEN p.revenue > 0 THEN round(p.contribution_margin / p.revenue * 100, 1) END AS margin_pct
    FROM v_job_profitability p JOIN moving_jobs j ON j.id = p.job_id JOIN customers c ON c.id = j.customer_id
    WHERE j.status = 'COMPLETED' AND j.completed_at >= ${range.start} AND j.completed_at < ${range.end}
    ORDER BY p.contribution_margin ASC`;
}

// ---------------------------------------------------------------------------
// Fleet, people, sales, operations
// ---------------------------------------------------------------------------
export async function vehicleReport(range: Range) {
  return prisma.$queryRaw<unknown[]>`
    WITH fuel AS (
      SELECT f.vehicle_id, SUM(f.litres) AS litres, SUM(e.amount) AS fuel_cost, MIN(f.odometer_km) AS odo_min, MAX(f.odometer_km) AS odo_max
      FROM fuel_logs f JOIN v_expenses_effective e ON e.id = f.expense_id
      WHERE f.filled_at >= ${range.start} AND f.filled_at < ${range.end} GROUP BY f.vehicle_id),
    maint AS (
      SELECT vehicle_id, SUM(amount) AS maint_cost FROM v_expenses_effective
      WHERE kind = 'MAINTENANCE' AND expense_date >= ${localDate(range.start)}::date AND expense_date < ${localDate(range.end)}::date GROUP BY vehicle_id),
    trips AS (
      SELECT vehicle_id, COUNT(*) AS jobs, SUM(actual_distance_km) AS gps_km,
             COUNT(DISTINCT (completed_at AT TIME ZONE 'Africa/Addis_Ababa')::date) AS active_days
      FROM moving_jobs WHERE status = 'COMPLETED' AND completed_at >= ${range.start} AND completed_at < ${range.end} GROUP BY vehicle_id)
    SELECT v.registration_number, v.name, v.type,
           COALESCE(t.jobs, 0)::int AS jobs, COALESCE(t.active_days, 0)::int AS active_days,
           COALESCE(t.gps_km, 0)::text AS gps_km, (f.odo_max - f.odo_min) AS odometer_km,
           COALESCE(f.litres, 0)::text AS litres, COALESCE(f.fuel_cost, 0)::text AS fuel_cost,
           COALESCE(m.maint_cost, 0)::text AS maintenance_cost,
           CASE WHEN f.litres > 0 AND f.odo_max > f.odo_min THEN round((f.odo_max - f.odo_min) / f.litres, 2) END AS km_per_litre,
           CASE WHEN COALESCE(t.gps_km, 0) > 0 THEN round((COALESCE(f.fuel_cost,0) + COALESCE(m.maint_cost,0)) / t.gps_km, 2) END AS cost_per_km
    FROM vehicles v
    LEFT JOIN fuel f ON f.vehicle_id = v.id LEFT JOIN maint m ON m.vehicle_id = v.id LEFT JOIN trips t ON t.vehicle_id = v.id
    WHERE v.deleted_at IS NULL ORDER BY v.registration_number`;
}

export async function employeeReport(range: Range) {
  return prisma.$queryRaw<unknown[]>`
    SELECT emp.code, emp.full_name, emp.primary_role,
           COUNT(DISTINCT a.job_id) FILTER (WHERE j.status = 'COMPLETED')::int AS jobs_completed,
           COALESCE((SELECT SUM(amount) FROM v_expenses_effective x WHERE x.employee_id = emp.id AND x.kind = 'BONUS'
                     AND x.expense_date >= ${localDate(range.start)}::date AND x.expense_date < ${localDate(range.end)}::date), 0)::text AS bonuses,
           COALESCE((SELECT SUM(amount) FROM v_expenses_effective x WHERE x.employee_id = emp.id AND x.kind = 'WAGE'
                     AND x.expense_date >= ${localDate(range.start)}::date AND x.expense_date < ${localDate(range.end)}::date), 0)::text AS wages,
           ROUND(AVG(j.customer_rating), 2) AS avg_customer_rating
    FROM employees emp
    LEFT JOIN job_assignments a ON a.employee_id = emp.id AND a.status NOT IN ('DECLINED','REMOVED')
    LEFT JOIN moving_jobs j ON j.id = a.job_id AND j.completed_at >= ${range.start} AND j.completed_at < ${range.end}
    WHERE emp.deleted_at IS NULL
    GROUP BY emp.id ORDER BY jobs_completed DESC`;
}

export async function leadSourceReport(range: Range) {
  return prisma.$queryRaw<unknown[]>`
    SELECT c.lead_source,
           COUNT(DISTINCT c.id)::int AS customers,
           COUNT(DISTINCT q.id)::int AS quotes,
           COUNT(DISTINCT q.id) FILTER (WHERE q.status = 'ACCEPTED')::int AS quotes_accepted,
           COUNT(DISTINCT j.id) FILTER (WHERE j.status = 'COMPLETED')::int AS jobs_completed,
           COALESCE(SUM(f.revenue) FILTER (WHERE j.status = 'COMPLETED'), 0)::text AS revenue
    FROM customers c
    LEFT JOIN quotes q ON q.customer_id = c.id AND q.created_at >= ${range.start} AND q.created_at < ${range.end}
    LEFT JOIN moving_jobs j ON j.customer_id = c.id AND j.completed_at >= ${range.start} AND j.completed_at < ${range.end}
    LEFT JOIN v_job_financials f ON f.job_id = j.id
    GROUP BY c.lead_source ORDER BY revenue DESC`;
}

export async function operationsReport(range: Range) {
  const [byStatus, onTime, cancellations, durations] = await Promise.all([
    prisma.$queryRaw<unknown[]>`SELECT status, COUNT(*)::int AS count FROM moving_jobs WHERE scheduled_start >= ${range.start} AND scheduled_start < ${range.end} AND deleted_at IS NULL GROUP BY status`,
    prisma.$queryRaw<unknown[]>`
      SELECT COUNT(*) FILTER (WHERE arrived_pickup_at <= scheduled_start + interval '15 minutes')::int AS on_time,
             COUNT(*) FILTER (WHERE arrived_pickup_at IS NOT NULL)::int AS measured,
             ROUND(AVG(EXTRACT(EPOCH FROM (arrived_pickup_at - scheduled_start)) / 60)::numeric, 1) AS avg_delay_minutes
      FROM moving_jobs WHERE scheduled_start >= ${range.start} AND scheduled_start < ${range.end}`,
    prisma.$queryRaw<unknown[]>`
      SELECT COALESCE(cancellation_reason, 'Unspecified') AS reason, COUNT(*)::int AS count
      FROM moving_jobs WHERE status = 'CANCELLED' AND cancelled_at >= ${range.start} AND cancelled_at < ${range.end} GROUP BY 1 ORDER BY 2 DESC`,
    prisma.$queryRaw<unknown[]>`
      SELECT service_type, COUNT(*)::int AS jobs,
             ROUND(AVG(EXTRACT(EPOCH FROM (completed_at - started_at)) / 3600)::numeric, 2) AS avg_hours,
             ROUND(AVG(customer_rating)::numeric, 2) AS avg_rating
      FROM moving_jobs WHERE status = 'COMPLETED' AND completed_at >= ${range.start} AND completed_at < ${range.end} GROUP BY service_type`,
  ]);
  return { byStatus, onTime, cancellations, durations };
}

/** End-of-day closing report pushed to the owner every evening (see jobs/scheduler.ts). */
export async function dailyClosing(range: Range) {
  const [pnl, cash, ops, pendingApprovals, openAdvances] = await Promise.all([
    profitAndLoss(range),
    cashFlow(range),
    operationsReport(range),
    prisma.expense.count({ where: { status: 'PENDING' } }),
    prisma.cashAdvance.findMany({ where: { status: { not: 'SETTLED' } }, include: { employee: { select: { fullName: true } } } }),
  ]);
  return { pnl, cash, ops, pendingApprovals, openAdvances };
}
