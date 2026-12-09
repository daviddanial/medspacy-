/**
 * Fix 07 — ledger entry forms: options, payment targets, full payment rule, the daily sheet,
 * monthly vehicle fuel, salary, receipt photos.
 */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.from(randomUUID())]);
let jobNumber = '';
let paymentId = '';
const cat = (code: string) => w.categories[code]!;

beforeAll(async () => {
  process.env.STORAGE_LOCAL_DIR = mkdtempSync(path.join(tmpdir(), 'receipts-'));
  w = await seedTestWorld();
  jobNumber = (await prisma.movingJob.findUniqueOrThrow({ where: { id: w.jobs.driversJob } })).number;
});

describe('Fix 07 — form options and payment targets', () => {
  it('admin gets the daily and monthly categories (with Fuel), trucks, salaried staff and rights', async () => {
    const r = await request(app).get('/api/v1/ledger/form-options').set(as(w.tokens.admin));
    expect(r.status).toBe(200);
    const codes = r.body.categories.map((c: { code: string }) => c.code);
    expect(codes).toEqual(expect.arrayContaining(['LABOR', 'PACKERS', 'SUPERVISOR', 'DRIVER', 'COMPETITOR', 'JORDAN', 'STAIRS', 'CONVEYOR', 'ADDITIONAL', 'MISC', 'FUEL_DAILY', 'PAINT_MATERIALS', 'VEHICLE_REPAIR', 'ENGINE_OIL', 'HOUSE_RENT', 'DONATION', 'OTHER_MONTHLY']));
    expect(r.body.can).toMatchObject({ income: true, dailyExpense: true, monthlyExpense: true, salary: true, jobRequired: false });
    expect(r.body.employees.some((e: { id: string }) => e.id === w.employees.supervisor)).toBe(true);
    expect(r.body.workers.some((e: { id: string }) => e.id === w.employees.packer)).toBe(true);
  });
  it('a supervisor may record income and daily expenses on own jobs, no salaries; a driver only gets truck costs', async () => {
    const r = await request(app).get('/api/v1/ledger/form-options').set(as(w.tokens.supervisor));
    expect(r.body.can).toMatchObject({ income: true, dailyExpense: true, monthlyExpense: false, salary: false, jobRequired: true });
    expect(r.body.employees).toEqual([]);
    // Fix 09: drivers may now open it, but only for their truck's fuel / oil / repair (packers still cannot)
    const d = (await request(app).get('/api/v1/ledger/form-options').set(as(w.tokens.driver))).body;
    expect(d.can).toMatchObject({ vehicleExpense: true, income: false, dailyExpense: false });
    expect((await request(app).get('/api/v1/ledger/form-options').set(as(w.tokens.packer))).status).toBe(403);
  });
  it('payment targets show the job balance and are searchable by number', async () => {
    const r = await request(app).get('/api/v1/ledger/payment-targets').query({ q: jobNumber }).set(as(w.tokens.admin));
    expect(r.status).toBe(200);
    expect(r.body[0]).toMatchObject({ kind: 'JOB', number: jobNumber, total: '20000.00', paid: '0.00', outstanding: '20000.00' });
  });
});

describe('Fix 07 — income: advance, then full payment', () => {
  const pay = (type: string, amount: string, extra: object = {}) => request(app).post('/api/v1/payments').set(as(w.tokens.admin))
    .send({ jobId: w.jobs.driversJob, type, method: 'CASH', amount, receivedAt: new Date().toISOString(), operationId: randomUUID(), ...extra });
  it('a "full payment" that leaves a balance is refused with the outstanding amount', async () => {
    const r = await pay('FINAL', '1000');
    expect(r.status).toBe(400);
    expect(r.body.error.code).toBe('FINAL_NOT_FULL');
    expect(r.body.error.message).toContain('20000.00');
  });
  it('advance 5,000 then full 15,000 → balance 0', async () => {
    const a = await pay('ADVANCE', '5000');
    expect(a.status, JSON.stringify(a.body)).toBe(201);
    paymentId = a.body.payment.id;
    const f = await pay('FINAL', '15000', { method: 'BANK_TRANSFER', transactionRef: `CBE-${randomUUID().slice(0, 8)}` });
    expect(f.status, JSON.stringify(f.body)).toBe(201);
    expect(f.body.balance.outstanding).toBe('0.00');
  });
});

describe('Fix 07 — daily sheet (several lines + total, all or nothing)', () => {
  const op = randomUUID();
  const sheet = (token: string, body: object) => request(app).post('/api/v1/expenses/sheet').set(as(token)).send({ expenseDate: '2031-03-10', paymentMethod: 'CASH', operationId: op, ...body });
  it('saves every filled line; fuel for the job needs only the amount; zero lines are ignored', async () => {
    await prisma.movingJob.update({ where: { id: w.jobs.driversJob }, data: { vehicleId: w.vehicleId } }); // fuel goes on the job's truck
    const r = await sheet(w.tokens.admin, { jobId: w.jobs.driversJob, lines: [
      { categoryId: cat('LABOR'), amount: '1000', employeeId: w.employees.driver2 }, { categoryId: cat('LABOR'), amount: '500', employeeId: w.employees.driver },
      { categoryId: cat('PACKERS'), amount: '2000', employeeId: w.employees.packer }, { categoryId: cat('FUEL_DAILY'), amount: '800' }, { categoryId: cat('MISC'), amount: '0' },
    ] });
    expect(r.status, JSON.stringify(r.body)).toBe(201);
    expect(r.body.total).toBe('4300.00');
    expect(r.body.expenses).toHaveLength(4);
    expect(r.body.expenses.every((e: { scope: string; jobId: string }) => e.scope === 'DAILY' && e.jobId === w.jobs.driversJob)).toBe(true);
    expect(r.body.expenses.find((e: { categoryId: string }) => e.categoryId === cat('FUEL_DAILY')).vehicleId).toBe(w.vehicleId);
  });
  it('sending the same sheet again does not save it twice', async () => {
    const r = await sheet(w.tokens.admin, { jobId: w.jobs.driversJob, lines: [{ categoryId: cat('LABOR'), amount: '1500' }] });
    expect(r.status).toBe(200);
    expect(r.body.replayed).toBe(true);
    expect(r.body.expenses).toHaveLength(4);
  });
  it('a monthly category on the daily sheet is refused, and nothing is saved', async () => {
    const r = await request(app).post('/api/v1/expenses/sheet').set(as(w.tokens.admin)).send({ expenseDate: '2031-03-10', paymentMethod: 'CASH', operationId: randomUUID(), jobId: w.jobs.driversJob,
      lines: [{ categoryId: cat('STAIRS'), amount: '300' }, { categoryId: cat('HOUSE_RENT'), amount: '15000' }] });
    expect(r.status).toBe(400);
    expect(r.body.error.code).toBe('NOT_DAILY');
    expect(await prisma.expense.count({ where: { amount: '300', expenseDate: new Date('2031-03-10') } })).toBe(0);
  });
  it('says in words what is missing: the person for Labor, the job for Stairs', async () => {
    const send = (lines: object[], extra: object = {}) => request(app).post('/api/v1/expenses/sheet').set(as(w.tokens.admin)).send({ expenseDate: '2031-03-10', paymentMethod: 'CASH', operationId: randomUUID(), lines, ...extra });
    const a = await send([{ categoryId: cat('LABOR'), amount: '100' }], { jobId: w.jobs.driversJob });
    expect([a.status, a.body.error.code, a.body.error.message]).toEqual([400, 'EMPLOYEE_REQUIRED', 'Labor: choose who was paid']);
    expect((await send([{ categoryId: cat('STAIRS'), amount: '100' }])).body.error.code).toBe('JOB_REQUIRED');
  });
  it('an empty sheet is refused; a supervisor must pick their own job', async () => {
    expect((await request(app).post('/api/v1/expenses/sheet').set(as(w.tokens.admin)).send({ expenseDate: '2031-03-10', paymentMethod: 'CASH', operationId: randomUUID(), lines: [{ categoryId: cat('MISC'), amount: '0' }] })).body.error.code).toBe('EMPTY_SHEET');
    expect((await request(app).post('/api/v1/expenses/sheet').set(as(w.tokens.supervisor)).send({ expenseDate: '2031-03-10', paymentMethod: 'CASH', operationId: randomUUID(), lines: [{ categoryId: cat('MISC'), amount: '50' }] })).status).toBe(403);
  });
  it('vehicle fuel (monthly) still needs litres, price and odometer', async () => {
    const r = await request(app).post('/api/v1/expenses').set(as(w.tokens.admin)).send({ categoryId: cat('FUEL_MONTHLY'), amount: '5000', expenseDate: '2031-03-10', paymentMethod: 'CASH', vehicleId: w.vehicleId, operationId: randomUUID() });
    expect(r.body.error.code).toBe('FUEL_DETAILS_REQUIRED');
  });
});

describe('Fix 07 — salary from the monthly expenses', () => {
  it('creates the salary of the month, pays it, and the ledger shows it as cash out', async () => {
    const now = new Date();
    const before = (await request(app).get('/api/v1/ledger/month').query({ year: now.getUTCFullYear(), month: now.getUTCMonth() + 1 }).set(as(w.tokens.admin))).body;
    const r = await request(app).post('/api/v1/ledger/salary').set(as(w.tokens.admin)).send({
      employeeId: w.employees.supervisor, periodYear: 2150 + Math.floor(Math.random() * 50), periodMonth: 3, grossSalary: '10000', paidNow: { method: 'BANK_TRANSFER', reference: 'CBE-1', paidAt: now.toISOString() },
    });
    expect(r.status, JSON.stringify(r.body)).toBe(201);
    expect(r.body.salaryPaymentId).toBeTruthy();
    expect(r.body.pensionEmployee).toBe('700.00');
    const after = (await request(app).get('/api/v1/ledger/month').query({ year: now.getUTCFullYear(), month: now.getUTCMonth() + 1 }).set(as(w.tokens.admin))).body;
    expect(Number(after.cashOut) - Number(before.cashOut)).toBeCloseTo(Number(r.body.netPayable), 2);
    const rows = (await request(app).get('/api/v1/ledger/entries').query({ kind: 'expense', scope: 'salary', year: now.getUTCFullYear(), month: now.getUTCMonth() + 1 }).set(as(w.tokens.admin))).body;
    expect(rows.find((x: { id: string }) => x.id === r.body.salaryPaymentId)).toMatchObject({ ownerType: 'SALARY_PAYMENT', scope: 'SALARY' });
    expect((await request(app).post('/api/v1/ledger/salary').set(as(w.tokens.supervisor)).send({ employeeId: w.employees.supervisor, periodYear: 2150, periodMonth: 4, grossSalary: '1' })).status).toBe(403);
  });
});

describe('Fix 07 — receipt photos', () => {
  const upload = (token: string, bytes: Buffer, name = 'r.jpg', owner = { ownerType: 'PAYMENT', ownerId: paymentId }) =>
    request(app).post('/api/v1/receipts').set(as(token)).field('ownerType', owner.ownerType).field('ownerId', owner.ownerId).attach('file', bytes, name);
  let receiptId = '';
  it('upload a bank screenshot to a payment; the same photo twice is stored once', async () => {
    const r = await upload(w.tokens.admin, JPEG);
    expect(r.status, JSON.stringify(r.body)).toBe(201);
    expect(r.body.mimeType).toBe('image/jpeg');
    receiptId = r.body.id;
    const again = await upload(w.tokens.admin, JPEG, 'copy.jpg');
    expect(again.status).toBe(200);
    expect(again.body.id).toBe(receiptId);
    const file = await request(app).get(`/api/v1/receipts/${receiptId}/file`).set(as(w.tokens.admin));
    expect(file.status).toBe(200);
    expect(Buffer.compare(file.body as Buffer, JPEG)).toBe(0);
  });
  it('the ledger row shows the photo count', async () => {
    const now = new Date();
    const rows = (await request(app).get('/api/v1/ledger/entries').query({ kind: 'income', year: now.getUTCFullYear(), month: now.getUTCMonth() + 1 }).set(as(w.tokens.admin))).body;
    expect(rows.find((x: { id: string }) => x.id === paymentId)).toMatchObject({ ownerType: 'PAYMENT', receipts: 1 });
  });
  it('not a photo → 415; someone unrelated → 403; remove hides it', async () => {
    expect((await upload(w.tokens.admin, Buffer.from('<html>hello</html>'), 'x.jpg')).status).toBe(415);
    expect((await upload(w.tokens.packer, Buffer.concat([JPEG, Buffer.from('x')]))).status).toBe(403);
    expect((await request(app).post(`/api/v1/receipts/${receiptId}/remove`).set(as(w.tokens.admin))).status).toBe(204);
    expect((await request(app).get('/api/v1/receipts').query({ ownerType: 'PAYMENT', ownerId: paymentId }).set(as(w.tokens.admin))).body).toEqual([]);
  });
  it('photos can be added to an expense of the daily sheet too', async () => {
    const e = await prisma.expense.findFirstOrThrow({ where: { jobId: w.jobs.driversJob } });
    expect((await upload(w.tokens.admin, Buffer.from('%PDF-1.4 test'), 'r.pdf', { ownerType: 'EXPENSE', ownerId: e.id })).status).toBe(201);
  });
});
