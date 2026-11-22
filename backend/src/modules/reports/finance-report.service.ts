import { prisma } from '../../lib/prisma.js';
import { addisMonthRange } from '../../lib/business-time.js';
import { money, toMoneyString } from '../../lib/money.js';

type Group = { key: string; label: string; amount: string; count: number };
type Bucket = Map<string, { label: string; amount: ReturnType<typeof money>; count: number }>;

const SERVICE_LABEL: Record<string, string> = {
  LOCAL_MOVE: 'Local move', INTERCITY_MOVE: 'Intercity move', OFFICE_MOVE: 'Office move',
  PACKING_ONLY: 'Packing only', STORAGE: 'Storage', LABOR_ONLY: 'Labour only',
};

const EXPENSE_GROUP: Record<string, string> = {
  LABOR: 'Labour', PACKERS: 'Labour', SUPERVISOR: 'Labour', DRIVER: 'Labour',
  STAIRS: 'Handling', CONVEYOR: 'Handling', ADDITIONAL: 'Handling',
  PAINT_MATERIALS: 'Packing materials', FUEL_DAILY: 'Fuel', FUEL_MONTHLY: 'Fuel',
  HOUSE_RENT: 'Office', TAX_FEES: 'Office', DONATION: 'Other', MISC: 'Other', OTHER_MONTHLY: 'Other', OTHER_OPERATIONAL: 'Other',
};

function add(bucket: Bucket, key: string, label: string, amount: string) {
  const current = bucket.get(key) ?? { label, amount: money(0), count: 0 };
  current.amount = current.amount.plus(money(amount));
  current.count += 1;
  bucket.set(key, current);
}
function groups(bucket: Bucket): Group[] {
  return [...bucket.entries()]
    .map(([key, v]) => ({ key, label: v.label, amount: toMoneyString(v.amount), count: v.count }))
    .sort((a, b) => money(b.amount).comparedTo(money(a.amount)));
}
function addisMonthKey(d: Date) {
  const local = new Date(d.getTime() + 3 * 3600_000);
  return `${local.getUTCFullYear()}-${String(local.getUTCMonth() + 1).padStart(2, '0')}`;
}
function addisMonthLabel(key: string) {
  const [y, m] = key.split('-').map(Number) as [number, number];
  const names = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return `${names[m - 1]} ${y}`;
}
function finalized(p: { job: { status: string; completionApprovedAt: Date | null } | null }) {
  return p.job?.status === 'COMPLETED' && p.job.completionApprovedAt != null;
}

export async function buildFinanceReport(month: string, groupBy: 'category' | 'subcategory', finalization: 'ALL' | 'FINALIZED' | 'UNFINALIZED') {
  const [y, m] = month.split('-').map(Number) as [number, number];
  const range = addisMonthRange(y, m);
  const trendStart = addisMonthRange(y - 1 + Math.floor((m - 1) / 12), ((m - 1) % 12) + 1).start;

  const [payments, expenses, trendPayments, trendExpenses, advances] = await Promise.all([
    prisma.payment.findMany({
      where: { status: 'APPROVED', receivedAt: { gte: range.start, lt: range.end } },
      include: { customer: { select: { id: true, fullName: true, primaryPhone: true } }, job: { select: { status: true, completionApprovedAt: true, serviceType: true } } },
    }),
    prisma.expense.findMany({
      where: { status: 'APPROVED', expenseDate: { gte: range.start, lt: range.end } },
      include: { category: { select: { code: true, nameEn: true } } },
    }),
    prisma.payment.findMany({ where: { status: 'APPROVED', receivedAt: { gte: trendStart, lt: range.end } }, select: { receivedAt: true, amount: true } }),
    prisma.expense.findMany({ where: { status: 'APPROVED', expenseDate: { gte: trendStart, lt: range.end } }, select: { expenseDate: true, amount: true } }),
    prisma.payment.findMany({
      where: { status: 'APPROVED', type: { in: ['ADVANCE', 'PARTIAL'] } },
      include: { customer: { select: { id: true, fullName: true, primaryPhone: true } }, job: { select: { number: true, status: true, completionApprovedAt: true } } },
      orderBy: { receivedAt: 'asc' },
    }),
  ]);

  const visiblePayments = payments.filter((p) => finalization === 'ALL' || (finalization === 'FINALIZED' ? finalized(p) : !finalized(p)));
  const income = new Map<string, { label: string; amount: ReturnType<typeof money>; count: number }>();
  for (const p of visiblePayments) {
    const key = groupBy === 'subcategory' ? p.type : (p.job?.serviceType ?? 'OTHER');
    const label = groupBy === 'subcategory' ? p.type.charAt(0) + p.type.slice(1).toLowerCase() : (SERVICE_LABEL[p.job?.serviceType ?? ''] ?? 'Other income');
    add(income, key, label, p.amount.toString());
  }
  const expense = new Map<string, { label: string; amount: ReturnType<typeof money>; count: number }>();
  for (const e of expenses) {
    const key = groupBy === 'subcategory' ? (EXPENSE_GROUP[e.category.code] ?? 'Other') : e.category.code;
    const label = groupBy === 'subcategory' ? (EXPENSE_GROUP[e.category.code] ?? 'Other') : e.category.nameEn;
    add(expense, key, label, e.amount.toString());
  }

  const trendMap = new Map<string, { income: ReturnType<typeof money>; expense: ReturnType<typeof money> }>();
  for (let i = 0; i < 12; i++) {
    const d = new Date(y, m - 12 + i, 1);
    const key = addisMonthKey(d);
    trendMap.set(key, { income: money(0), expense: money(0) });
  }
  for (const p of trendPayments) {
    const key = addisMonthKey(p.receivedAt); const cur = trendMap.get(key); if (cur) cur.income = cur.income.plus(money(p.amount));
  }
  for (const e of trendExpenses) {
    const key = addisMonthKey(e.expenseDate); const cur = trendMap.get(key); if (cur) cur.expense = cur.expense.plus(money(e.amount));
  }

  const byCustomer = new Map<string, { customerId: string; customerName: string; phone: string | null; amount: ReturnType<typeof money>; finalizedAmount: ReturnType<typeof money>; unfinalizedAmount: ReturnType<typeof money>; count: number; unfinalizedCount: number; oldest: Date; jobs: Set<string> }>();
  for (const p of advances) {
    const cur = byCustomer.get(p.customerId) ?? {
      customerId: p.customerId, customerName: p.customer.fullName, phone: p.customer.primaryPhone,
      amount: money(0), finalizedAmount: money(0), unfinalizedAmount: money(0), count: 0, unfinalizedCount: 0, oldest: p.receivedAt, jobs: new Set<string>(),
    };
    cur.amount = cur.amount.plus(money(p.amount));
    cur.count += 1;
    if (finalized(p)) cur.finalizedAmount = cur.finalizedAmount.plus(money(p.amount));
    else { cur.unfinalizedAmount = cur.unfinalizedAmount.plus(money(p.amount)); cur.unfinalizedCount += 1; }
    if (p.receivedAt < cur.oldest) cur.oldest = p.receivedAt;
    if (p.job?.number) cur.jobs.add(p.job.number);
    byCustomer.set(p.customerId, cur);
  }
  const advanceRows = [...byCustomer.values()].map((r) => ({
    customerId: r.customerId, customerName: r.customerName, phone: r.phone,
    amount: toMoneyString(r.amount), unfinalizedAmount: toMoneyString(r.unfinalizedAmount), finalizedAmount: toMoneyString(r.finalizedAmount),
    count: r.count, unfinalizedCount: r.unfinalizedCount, jobs: [...r.jobs],
    daysOutstanding: Math.max(0, Math.floor((Date.now() - r.oldest.getTime()) / 86400_000)),
  })).sort((a, b) => money(b.unfinalizedAmount).comparedTo(money(a.unfinalizedAmount)));
  const advanceTotal = advanceRows.reduce((s, r) => s.plus(money(r.unfinalizedAmount)), money(0));

  return {
    month,
    range: { from: range.start.toISOString(), to: range.end.toISOString() },
    income: {
      total: toMoneyString(visiblePayments.reduce((s, p) => s.plus(money(p.amount)), money(0))),
      count: visiblePayments.length, groups: groups(income),
    },
    expense: {
      total: toMoneyString(expenses.reduce((s, e) => s.plus(money(e.amount)), money(0))),
      count: expenses.length, groups: groups(expense),
    },
    trend: [...trendMap.entries()].map(([key, v]) => ({ month: key, label: addisMonthLabel(key), income: toMoneyString(v.income), expense: toMoneyString(v.expense) })),
    advances: {
      total: toMoneyString(advanceTotal), customers: advanceRows.filter((r) => money(r.unfinalizedAmount).gt(0)).length,
      rows: advanceRows,
    },
  };
}
