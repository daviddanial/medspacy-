/** Fix 04 — Reports by day / week / month / year (deltas, so re-runs on the same DB stay valid). */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const summary = async (granularity: string, date: string, kind = 'INCOME', calendar = 'GREGORIAN') =>
  (await request(app).get('/api/v1/reports/period-summary').query({ granularity, date, kind, calendar }).set(as(w.tokens.admin))).body;
const pay = (amount: string, at: string) => request(app).post('/api/v1/payments').set(as(w.tokens.admin))
  .send({ jobId: w.jobs.driversJob, type: 'PARTIAL', method: 'CASH', amount, receivedAt: new Date(`${at}+03:00`).toISOString(), operationId: randomUUID() });

// 2032-03-01 is a Monday. Week = 03-01..03-07; previous week = 02-23..02-29 (2032 is a leap year).
let before: Record<string, Awaited<ReturnType<typeof summary>>> = {};
beforeAll(async () => {
  w = await seedTestWorld();
  before = {
    day: await summary('DAY', '2032-03-01'), week: await summary('WEEK', '2032-03-03'), month: await summary('MONTH', '2032-03-15'),
    etMonth: await summary('MONTH', '2032-03-03', 'INCOME', 'ETHIOPIAN'), weekExp: await summary('WEEK', '2032-03-03', 'EXPENSE'),
  };
  for (const [a, t] of [['1000', '2032-03-01T10:00:00'], ['500', '2032-03-03T15:00:00'], ['200', '2032-03-08T09:00:00'], ['300', '2032-02-27T11:00:00']] as const) {
    const r = await pay(a, t);
    expect(r.status, JSON.stringify(r.body)).toBe(201);
  }
  for (const [code, amount, date, extra] of [['BONUS_DRIVER', '250', '2032-03-02', { employeeId: w.employees.driver, jobId: w.jobs.driversJob }], ['MISC', '100', '2032-03-05', {}]] as const) {
    const r = await request(app).post('/api/v1/expenses').set(as(w.tokens.admin)).send({ categoryId: w.categories[code], amount, expenseDate: date, paymentMethod: 'CASH', operationId: randomUUID(), ...extra });
    expect(r.status, JSON.stringify(r.body)).toBe(201);
  }
});

const delta = (after: { total: string }, b: { total: string }) => Number(after.total) - Number(b.total);

describe('Fix 04 report periods', () => {
  it('DAY: only that Addis day', async () => {
    const s = await summary('DAY', '2032-03-01');
    expect(delta(s, before.day)).toBe(1000);
    expect(s.period.label.en).toBe('Mar 1, 2032');
    expect(s.series).toHaveLength(14);
    expect(s.series.at(-1).selected).toBe(true);
  });

  it('WEEK: Monday–Sunday, with previous week for % change', async () => {
    const s = await summary('WEEK', '2032-03-03');
    expect([s.period.start, s.period.endExclusive]).toEqual(['2032-03-01', '2032-03-08']);
    expect(delta(s, before.week)).toBe(1500);
    expect(Number(s.previous.total) - Number(before.week.previous.total)).toBe(300);
    expect(s.series).toHaveLength(12);
    expect(s.byCategory.find((c: { code: string }) => c.code === 'LOCAL_MOVE').label).toBe('Local move');
  });

  it('WEEK expenses by category, and the chart carries both income and expense', async () => {
    const s = await summary('WEEK', '2032-03-03', 'EXPENSE');
    expect(delta(s, before.weekExp)).toBe(350);
    const last = s.series.at(-1);
    expect(Number(last.expense)).toBeGreaterThanOrEqual(350);
    expect(Number(last.income)).toBeGreaterThanOrEqual(1500);
  });

  it('MONTH: Gregorian March vs Ethiopian month (Yekatit 2024 spans Feb–Mar)', async () => {
    expect(delta(await summary('MONTH', '2032-03-15'), before.month)).toBe(1700);
    const et = await summary('MONTH', '2032-03-03', 'INCOME', 'ETHIOPIAN');
    expect(et.period.label.en).toBe('Yekatit 2024');
    expect(delta(et, before.etMonth)).toBe(2000); // 02-27 … 03-08 all inside Yekatit
  });

  it('YEAR and default date work; drivers are refused', async () => {
    expect((await summary('YEAR', '2032-06-01')).series).toHaveLength(5);
    const r = await request(app).get('/api/v1/reports/period-summary').set(as(w.tokens.driver));
    expect(r.status).toBe(403);
  });
});
