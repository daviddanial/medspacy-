/**
 * Fix 05 (B) — P&L for any period. Uses a far-future Gregorian month (unique per run) so data never mixes.
 * Cross-checks: (1) the Gregorian-month P&L equals the classic monthly P&L; (2) the daily P&Ls of the
 * month add up exactly to the month; (3) a week carries 7/31 of the month's rent.
 */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { sum, toMoneyString } from '../../src/lib/money.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const Y = 2040 + Math.floor(Math.random() * 50); // unique year per run; we use its May (31 days)
const day = (d: number) => `${Y}-05-${String(d).padStart(2, '0')}`;
const pnl = async (granularity: string, date: string, calendar = 'GREGORIAN') =>
  (await request(app).get('/api/v1/reports/profit-loss-period').query({ granularity, date, calendar }).set(as(w.tokens.admin))).body;

beforeAll(async () => {
  w = await seedTestWorld();
  // completed job on May 10 (revenue 20,000), cash 5,000 on May 3
  const job = await prisma.movingJob.findUniqueOrThrow({ where: { id: w.jobs.driversJob } });
  await prisma.movingJob.update({ where: { id: job.id }, data: { status: 'COMPLETED', completedAt: new Date(`${day(10)}T10:00:00+03:00`) } });
  await prisma.payment.create({ data: { customerId: job.customerId, jobId: job.id, type: 'ADVANCE', method: 'CASH', amount: '5000', receivedAt: new Date(`${day(3)}T09:00:00+03:00`), receivedById: (await prisma.user.findFirstOrThrow()).id } });
  const cat = async (code: string) => (await prisma.expenseCategory.findUniqueOrThrow({ where: { code } })).id;
  const admin = (await prisma.user.findFirstOrThrow({ where: { role: { code: 'ADMIN' } } })).id;
  const exp = (code: string, amount: string, date: string, scope: 'DAILY' | 'MONTHLY', extra: object = {}) => cat(code).then((categoryId) =>
    prisma.expense.create({ data: { scope, categoryId, amount, expenseDate: new Date(date), periodYear: Y, periodMonth: 5, paymentMethod: 'CASH', status: 'APPROVED', recordedById: admin, approvedById: admin, ...extra } }));
  await exp('MISC', '1250', day(12), 'DAILY');
  await exp('HOUSE_RENT', '15500', day(1), 'MONTHLY'); // 500 per day over May's 31 days
  await prisma.salaryRecord.create({ data: { employeeId: w.employees.supervisor, periodYear: Y, periodMonth: 5, position: 'Supervisor', grossSalary: '6200', pensionEmployer: '682', netPayable: '5000', createdById: admin } });
});

describe('Fix 05 — P&L by period', () => {
  it('Gregorian month equals the classic monthly P&L', async () => {
    const m = await pnl('MONTH', day(15));
    const classic = (await request(app).get('/api/v1/reports/profit-loss').query({ preset: 'CUSTOM', from: day(1), to: day(31) }).set(as(w.tokens.admin))).body;
    expect(m.statement).toMatchObject({ recognisedRevenue: '20000.00', cashReceived: '5000.00', outstanding: '15000.00', dailyExpenses: '1250.00', monthlyExpenses: '15500.00', salaries: '6882.00', totalExpenses: '23632.00', netProfit: '-3632.00', isLoss: true });
    expect([m.statement.recognisedRevenue, m.statement.totalExpenses, m.statement.netProfit]).toEqual([classic.grossRevenue, classic.totalExpenses, classic.netProfit]);
    expect(m.monthlyCostsSpread).toBe(false);
  });

  it('the 31 daily statements add up exactly to the month', async () => {
    const days = await Promise.all(Array.from({ length: 31 }, (_, i) => pnl('DAY', day(i + 1))));
    expect(toMoneyString(sum(days.map((d) => d.statement.netProfit)))).toBe('-3632.00');
    expect(days[0].statement.monthlyExpenses).toBe('500.00'); // 15,500 / 31
    expect(days[9].statement.recognisedRevenue).toBe('20000.00');
    expect(days[0].monthlyCostsSpread).toBe(true);
  });

  it('a week carries 7 days of rent and salary; series and previous period are returned', async () => {
    const wk = await pnl('WEEK', day(12));
    expect(wk.statement.monthlyExpenses).toBe('3500.00'); // 7 × 500
    expect(wk.statement.salaries).toBe('1554.00'); // 7 × (6,882 / 31 = 222.00)
    expect(wk.series).toHaveLength(12);
    expect(wk.series.at(-1).selected).toBe(true);
    expect(wk.previous.label.en).toMatch(/May|Apr/);
  });

  it('drivers are refused', async () => {
    expect((await request(app).get('/api/v1/reports/profit-loss-period').set(as(w.tokens.driver))).status).toBe(403);
  });
});
