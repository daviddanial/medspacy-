/**
 * Fix 08 (A) — category → subcategory breakdown under the Reports screen.
 *   EXPENSE: category = a group of expense categories (Crew & labour, Fuel, Job extras, …),
 *            subcategory = the expense category itself (Labor, Packers, Stairs, …);
 *            salaries paid are the "Salaries" category, by position (cash, by payment date).
 *   INCOME:  category = service type (Local move, Office move, …),
 *            subcategory = payment type (Advance, Partial, Full payment, Refund).
 * Colours follow the ENTITY: every category has a fixed `slot` (0–7) that never depends on rank.
 * The same period rules as /reports/period-summary, so the totals match the card above it.
 */
import { prisma } from '../../lib/prisma.js';
import { money, toMoneyString, Decimal } from '../../lib/money.js';
import { DEFAULT_SERIES, lastPeriods, periodContaining, periodInstants, ymd, type CalendarKind, type Granularity, type Period } from './report-period.js';

export const EXPENSE_GROUPS: { code: string; label: string; members: string[] }[] = [
  { code: 'CREW', label: 'Crew & labour', members: ['LABOR', 'PACKERS', 'SUPERVISOR', 'DRIVER', 'BONUS_LABOR', 'BONUS_PACKER', 'BONUS_SUPERVISOR', 'BONUS_DRIVER'] },
  { code: 'FUEL', label: 'Fuel', members: ['FUEL_DAILY', 'FUEL_MONTHLY'] },
  { code: 'JOB_EXTRAS', label: 'Job extras', members: ['COMPETITOR', 'JORDAN', 'STAIRS', 'CONVEYOR', 'ADDITIONAL', 'DAMAGE_SETTLEMENT'] },
  { code: 'VEHICLE', label: 'Vehicle & maintenance', members: ['VEHICLE_REPAIR', 'ENGINE_OIL'] },
  { code: 'SALARIES', label: 'Salaries', members: [] }, // SALARY_<ROLE>
  { code: 'RENT_OFFICE', label: 'Rent, tax & office', members: ['HOUSE_RENT', 'TAX_FEES'] },
  { code: 'MATERIALS', label: 'Materials', members: ['PAINT_MATERIALS'] },
  { code: 'OTHER', label: 'Donations & other', members: ['DONATION', 'MISC', 'OTHER_OPERATIONAL', 'OTHER_MONTHLY'] }, // + any unknown code
];
export const INCOME_GROUPS: { code: string; label: string }[] = [
  { code: 'LOCAL_MOVE', label: 'Local move' }, { code: 'OFFICE_MOVE', label: 'Office move' }, { code: 'INTERCITY_MOVE', label: 'Intercity move' },
  { code: 'PACKING_ONLY', label: 'Packing only' }, { code: 'LABOR_ONLY', label: 'Labour only' }, { code: 'STORAGE', label: 'Storage' },
  { code: 'NO_JOB_YET', label: 'Advance (no job yet)' },
];
export const PAYMENT_TYPE_LABEL: Record<string, string> = { ADVANCE: 'Advance', PARTIAL: 'Partial', FINAL: 'Full payment', REFUND: 'Refund' };
const PAYMENT_TYPE_ORDER = ['ADVANCE', 'PARTIAL', 'FINAL', 'REFUND'];

/** Pure: which category (group) an expense subcategory belongs to. */
export function expenseGroupOf(subCode: string): string {
  if (subCode.startsWith('SALARY')) return 'SALARIES';
  return EXPENSE_GROUPS.find((g) => g.members.includes(subCode))?.code ?? 'OTHER';
}

export interface Row { day: string; group: string; sub: string; subLabel: string; order: number; total: string; n: number }

/** Pure: rows → categories with subcategories, shares and one value per bar. Unit-tested. */
export function buildBreakdown(rows: Row[], period: Period, bars: Period[], kind: 'INCOME' | 'EXPENSE') {
  const inP = (day: string, p: Period) => day >= ymd(p.start) && day < ymd(p.endExclusive);
  const groups = kind === 'EXPENSE' ? EXPENSE_GROUPS.map((g) => ({ code: g.code, label: g.label })) : INCOME_GROUPS;
  const current = rows.filter((r) => inP(r.day, period));
  const total = current.reduce((a, r) => a.plus(money(r.total)), new Decimal(0));
  const pct = (v: Decimal) => (total.isZero() ? 0 : Number(v.div(total).times(100).toFixed(1)));
  const series = (pick: (r: Row) => boolean) => bars.map((b) => toMoneyString(rows.filter((r) => pick(r) && inP(r.day, b)).reduce((a, r) => a.plus(money(r.total)), new Decimal(0))));
  const categories = groups
    .map((g, slot) => {
      const mine = current.filter((r) => r.group === g.code);
      const subs = new Map<string, { label: string; order: number; total: Decimal; n: number }>();
      for (const r of mine) {
        const s = subs.get(r.sub) ?? { label: r.subLabel, order: r.order, total: new Decimal(0), n: 0 };
        s.total = s.total.plus(money(r.total)); s.n += r.n;
        subs.set(r.sub, s);
      }
      // subcategories that appear anywhere in the chart range keep their line (and colour) even when 0 now
      for (const r of rows.filter((x) => x.group === g.code && !subs.has(x.sub))) subs.set(r.sub, { label: r.subLabel, order: r.order, total: new Decimal(0), n: 0 });
      const gTotal = [...subs.values()].reduce((a, s) => a.plus(s.total), new Decimal(0));
      return {
        code: g.code, label: g.label, slot, total: toMoneyString(gTotal), share: pct(gTotal), count: mine.reduce((a, r) => a + r.n, 0),
        series: series((r) => r.group === g.code),
        subcategories: [...subs.entries()]
          .sort((a, b) => a[1].order - b[1].order) // fixed order → fixed line colour
          .filter(([, s]) => !s.total.isZero()) // a current-period report never shows a zero slice
          .map(([code, s], i) => ({ code, label: s.label, slot: i, total: toMoneyString(s.total), share: pct(s.total), count: s.n, series: series((r) => r.group === g.code && r.sub === code) })),
      };
    })
    .filter((c) => c.subcategories.length > 0);
  return { total: toMoneyString(total), categories };
}

async function rowsFor(kind: 'INCOME' | 'EXPENSE', start: Date, end: Date): Promise<Row[]> {
  const local = (d: Date) => new Date(d.getTime() + 3 * 3600_000).toISOString().slice(0, 10);
  if (kind === 'INCOME') {
    const r = await prisma.$queryRaw<{ day: string; grp: string; sub: string; total: string; n: number }[]>`
      SELECT (p.received_at AT TIME ZONE 'Africa/Addis_Ababa')::date::text AS day, COALESCE(j.service_type, 'NO_JOB_YET') AS grp, p.type::text AS sub,
             SUM(CASE WHEN p.type = 'REFUND' THEN -p.amount ELSE p.amount END)::text AS total, COUNT(*)::int AS n
      FROM payments p LEFT JOIN moving_jobs j ON j.id = p.job_id
      WHERE p.status = 'APPROVED' AND p.received_at >= ${start} AND p.received_at < ${end}
      GROUP BY 1, 2, 3`;
    return r.map((x) => ({ day: x.day, group: x.grp, sub: x.sub, subLabel: PAYMENT_TYPE_LABEL[x.sub] ?? x.sub, order: PAYMENT_TYPE_ORDER.indexOf(x.sub), total: x.total, n: x.n }));
  }
  const [exp, sal] = await Promise.all([
    prisma.$queryRaw<{ day: string; sub: string; label: string; ord: number; total: string; n: number }[]>`
      SELECT x.expense_date::text AS day, x.category_code AS sub, c.name_en AS label, c.sort_order AS ord, SUM(x.amount)::text AS total, COUNT(*)::int AS n
      FROM v_expenses_effective x JOIN expense_categories c ON c.id = x.category_id
      WHERE x.expense_date >= ${local(start)}::date AND x.expense_date < ${local(end)}::date
      GROUP BY 1, 2, 3, 4`,
    prisma.$queryRaw<{ day: string; role: string; total: string; n: number }[]>`
      SELECT (sp.paid_at AT TIME ZONE 'Africa/Addis_Ababa')::date::text AS day, e.primary_role::text AS role, SUM(sp.amount)::text AS total, COUNT(*)::int AS n
      FROM salary_payments sp JOIN salary_records sr ON sr.id = sp.salary_record_id JOIN employees e ON e.id = sr.employee_id
      WHERE sp.paid_at >= ${start} AND sp.paid_at < ${end}
      GROUP BY 1, 2`,
  ]);
  return [
    ...exp.map((x) => ({ day: x.day, group: expenseGroupOf(x.sub), sub: x.sub, subLabel: x.label, order: x.ord, total: x.total, n: x.n })),
    ...sal.map((x) => ({ day: x.day, group: 'SALARIES', sub: `SALARY_${x.role}`, subLabel: `Salary · ${x.role.charAt(0)}${x.role.slice(1).toLowerCase()}`, order: 1000, total: x.total, n: x.n })),
  ];
}

export async function breakdown(input: { granularity: Granularity; calendar: CalendarKind; date: { year: number; month: number; day: number }; kind: 'INCOME' | 'EXPENSE'; series?: number }) {
  const period = periodContaining(input.date, input.granularity, input.calendar);
  const bars = lastPeriods(period, Math.min(input.series ?? DEFAULT_SERIES[input.granularity], 24));
  const rows = await rowsFor(input.kind, periodInstants(bars[0]!).start, periodInstants(period).end);
  return {
    period: { key: period.key, label: period.label, start: ymd(period.start), endExclusive: ymd(period.endExclusive) },
    kind: input.kind,
    bars: bars.map((b) => ({ key: b.key, short: b.short, label: b.label, start: ymd(b.start), selected: b.key === period.key })),
    ...buildBreakdown(rows, period, bars, input.kind),
  };
}

/** The entries behind one subcategory in the period ("with its date"), newest first, max 200. */
export async function breakdownEntries(input: { granularity: Granularity; calendar: CalendarKind; date: { year: number; month: number; day: number }; kind: 'INCOME' | 'EXPENSE'; category: string; subcategory: string }) {
  const period = periodContaining(input.date, input.granularity, input.calendar);
  const { start, end } = periodInstants(period);
  const local = (d: Date) => new Date(d.getTime() + 3 * 3600_000).toISOString().slice(0, 10);
  if (input.kind === 'INCOME') {
    const rows = await prisma.payment.findMany({
      where: { status: 'APPROVED', type: input.subcategory as 'ADVANCE', receivedAt: { gte: start, lt: end },
        ...(input.category === 'NO_JOB_YET' ? { jobId: null } : { job: { serviceType: input.category } }) },
      include: { customer: { select: { fullName: true } }, job: { select: { number: true } } }, orderBy: { receivedAt: 'desc' }, take: 200,
    });
    return rows.map((p) => ({ id: p.id, ownerType: 'PAYMENT', date: local(p.receivedAt), title: p.customer.fullName, reference: [p.job?.number, p.receiptNumber].filter(Boolean).join(' · '),
      amount: toMoneyString(p.type === 'REFUND' ? money(p.amount.toString()).negated() : money(p.amount.toString())), note: p.notes }));
  }
  if (input.subcategory.startsWith('SALARY_')) {
    const role = input.subcategory.slice('SALARY_'.length);
    const rows = await prisma.$queryRaw<{ id: string; paid_at: Date; amount: string; full_name: string; reference: string | null; period: string }[]>`
      SELECT sp.id::text, sp.paid_at, sp.amount::text, e.full_name, sp.reference, (sr.period_year || '-' || lpad(sr.period_month::text, 2, '0')) AS period
      FROM salary_payments sp JOIN salary_records sr ON sr.id = sp.salary_record_id JOIN employees e ON e.id = sr.employee_id
      WHERE sp.paid_at >= ${start} AND sp.paid_at < ${end} AND e.primary_role::text = ${role} ORDER BY sp.paid_at DESC LIMIT 200`;
    return rows.map((s) => ({ id: s.id, ownerType: 'SALARY_PAYMENT', date: local(s.paid_at), title: s.full_name, reference: `for ${s.period}`, amount: toMoneyString(money(s.amount)), note: s.reference }));
  }
  const rows = await prisma.expense.findMany({
    where: { status: 'APPROVED', reversalOfId: null, category: { code: input.subcategory }, expenseDate: { gte: new Date(local(start)), lt: new Date(local(end)) } },
    include: { job: { select: { number: true } }, employee: { select: { fullName: true } } }, orderBy: { expenseDate: 'desc' }, take: 200,
  });
  return rows.map((e) => ({ id: e.id, ownerType: 'EXPENSE', date: e.expenseDate.toISOString().slice(0, 10), title: e.employee?.fullName ?? e.vendor ?? e.description ?? e.number,
    reference: [e.number, e.job?.number].filter(Boolean).join(' · '), amount: toMoneyString(money(e.amount.toString())), note: e.description }));
}
