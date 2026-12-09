/**
 * Fix 05 (C, D, E) — ledger endpoints (the v1.6 404), the /meta version check, and optional crew task times.
 */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
const pad = (n: number) => String(n).padStart(2, '0');
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const Y = 2100 + Math.floor(Math.random() * 100); // unique year…
const M = 1 + Math.floor(Math.random() * 12); // …and month per run
let jobId: string;

beforeAll(async () => {
  w = await seedTestWorld();
  const admin = (await prisma.user.findFirstOrThrow({ where: { role: { code: 'ADMIN' } } })).id;
  const job = await prisma.movingJob.findUniqueOrThrow({ where: { id: w.jobs.driversJob } });
  await prisma.payment.create({ data: { customerId: job.customerId, jobId: job.id, type: 'ADVANCE', method: 'CASH', amount: '8000', receivedAt: new Date(`${Y}-${pad(M)}-05T09:00:00+03:00`), receivedById: admin } });
  await prisma.payment.create({ data: { customerId: job.customerId, jobId: job.id, type: 'REFUND', method: 'CASH', amount: '500', receivedAt: new Date(`${Y}-${pad(M)}-06T09:00:00+03:00`), receivedById: admin } });
  await prisma.expense.create({ data: { scope: 'DAILY', categoryId: w.categories.MISC!, amount: '1200', expenseDate: new Date(`${Y}-${pad(M)}-07`), periodYear: Y, periodMonth: M, paymentMethod: 'CASH', status: 'APPROVED', recordedById: admin, approvedById: admin } });
  await prisma.expense.create({ data: { scope: 'DAILY', categoryId: w.categories.MISC!, amount: '300', expenseDate: new Date(`${Y}-${pad(M)}-08`), periodYear: Y, periodMonth: M, paymentMethod: 'CASH', status: 'PENDING', recordedById: admin, description: 'fuel' } });

  // task-log job: scheduled "today", packer + supervisor on the crew
  const start = new Date(Date.now() - 2 * 3600_000), end = new Date(Date.now() + 4 * 3600_000);
  const j = await prisma.movingJob.create({ data: { number: `TL-${randomUUID().slice(0, 8)}`, customerId: job.customerId, scheduledStart: start, scheduledEnd: end, pickupLocationId: job.pickupLocationId, destinationLocationId: job.destinationLocationId, agreedPrice: '1000', status: 'PACKING', createdById: admin } });
  jobId = j.id;
  for (const [employeeId, role] of [[w.employees.packer, 'PACKER'], [w.employees.supervisor, 'SUPERVISOR']] as const) {
    await prisma.jobAssignment.create({ data: { jobId, employeeId, role, windowStart: start, windowEnd: end, assignedById: admin } });
  }
});

describe('Fix 05 — ledger API', () => {
  it('month totals are cash in/out (refund negative, pending expense excluded)', async () => {
    const r = await request(app).get('/api/v1/ledger/month').query({ year: Y, month: M }).set(as(w.tokens.admin));
    expect(r.status).toBe(200);
    expect(r.body).toMatchObject({ cashIn: '7500.00', cashOut: '1200.00', net: '6300.00', incomeCount: 2, expenseCount: 1 });
  });
  it('entries per tab, never mixed', async () => {
    const inc = (await request(app).get('/api/v1/ledger/entries').query({ kind: 'income', year: Y, month: M }).set(as(w.tokens.admin))).body;
    const exp = (await request(app).get('/api/v1/ledger/entries').query({ kind: 'expense', year: Y, month: M }).set(as(w.tokens.admin))).body;
    expect(inc.map((e: { amount: string }) => e.amount).sort()).toEqual(['-500.00', '8000.00']);
    expect(inc.every((e: { kind: string }) => e.kind === 'income')).toBe(true);
    expect(exp).toHaveLength(2);
    expect(exp.find((e: { finalized: boolean }) => !e.finalized).note).toMatch(/awaiting approval · fuel/);
  });
  it('field staff cannot read the ledger', async () => {
    for (const t of [w.tokens.driver, w.tokens.packer]) expect((await request(app).get('/api/v1/ledger/month').query({ year: Y, month: M }).set(as(t))).status).toBe(403);
  });
});

describe('Fix 05 — /meta and unknown paths', () => {
  it('unknown API paths answer JSON ROUTE_NOT_FOUND (the app shows "server needs the update")', async () => {
    const r = await request(app).get('/api/v1/no-such-thing').set(as(w.tokens.admin));
    expect(r.status).toBe(404);
    expect(r.body.error.code).toBe('ROUTE_NOT_FOUND');
  });
  it('is public and lists features', async () => {
    const r = await request(app).get('/api/v1/meta');
    expect(r.status).toBe(200);
    expect(r.body.apiVersion).toMatch(/^1\.(?:[789]|1[0-4])\.\d+$/);
    expect(r.body.features).toEqual(expect.arrayContaining(['ledger', 'pnl_periods', 'task_logs']));
  });
});

describe('Fix 05 — optional crew task times', () => {
  it('packer starts now, finishes; replay is idempotent; double start is refused', async () => {
    const op = randomUUID();
    const s = await request(app).post(`/api/v1/jobs/${jobId}/tasks`).set(as(w.tokens.packer)).send({ task: 'PACKING', operationId: op });
    expect(s.status).toBe(201);
    expect(s.body.log.startSource).toBe('NOW');
    expect((await request(app).post(`/api/v1/jobs/${jobId}/tasks`).set(as(w.tokens.packer)).send({ task: 'PACKING', operationId: op })).status).toBe(200);
    const dbl = await request(app).post(`/api/v1/jobs/${jobId}/tasks`).set(as(w.tokens.packer)).send({ task: 'PACKING', operationId: randomUUID() });
    expect(dbl.status).toBe(409);
    const f = await request(app).post(`/api/v1/jobs/${jobId}/tasks/${s.body.log.id}/finish`).set(as(w.tokens.packer)).send({});
    expect(f.status).toBe(200);
    expect(f.body.endedAt).toBeTruthy();
  });
  it('a picked earlier time is MANUAL; a future time is refused', async () => {
    const t = new Date(Date.now() - 90 * 60_000).toISOString();
    const r = await request(app).post(`/api/v1/jobs/${jobId}/tasks`).set(as(w.tokens.packer)).send({ task: 'LOADING', startedAt: t, operationId: randomUUID() });
    expect(r.status).toBe(201);
    expect(r.body.log.startSource).toBe('MANUAL');
    const fut = await request(app).post(`/api/v1/jobs/${jobId}/tasks`).set(as(w.tokens.packer)).send({ task: 'UNLOADING', startedAt: new Date(Date.now() + 3600_000).toISOString(), operationId: randomUUID() });
    expect(fut.status).toBe(422);
  });
  it('supervisor may log for crew; a packer may not log for others; other jobs are invisible', async () => {
    expect((await request(app).post(`/api/v1/jobs/${jobId}/tasks`).set(as(w.tokens.supervisor)).send({ task: 'ASSEMBLY', employeeId: w.employees.packer, operationId: randomUUID() })).status).toBe(201);
    expect((await request(app).post(`/api/v1/jobs/${jobId}/tasks`).set(as(w.tokens.packer)).send({ task: 'OTHER', employeeId: w.employees.supervisor, operationId: randomUUID() })).status).toBe(403);
    expect((await request(app).post(`/api/v1/jobs/${w.jobs.otherDriversJob}/tasks`).set(as(w.tokens.packer)).send({ task: 'PACKING', operationId: randomUUID() })).status).toBe(404); // other jobs are invisible
  });
  it('offline: start and finish in ONE sync batch (finish refers to the start operation)', async () => {
    const startOp = randomUUID();
    const r = await request(app).post('/api/v1/sync/push').set(as(w.tokens.packer)).send({ deviceId: 'test', operations: [
      { type: 'TASK_LOG', operationId: startOp, jobId, payload: { action: 'start', task: 'UNPACKING', startedAt: new Date(Date.now() - 30 * 60_000).toISOString() } },
      { type: 'TASK_LOG', operationId: randomUUID(), jobId, payload: { action: 'finish', startOperationId: startOp } },
    ] });
    expect(r.status).toBe(200);
    expect(r.body.results.map((x: { status: string }) => x.status)).toEqual(['APPLIED', 'APPLIED']);
    const log = await prisma.jobTaskLog.findUniqueOrThrow({ where: { operationId: startOp } });
    expect(log.endedAt).not.toBeNull();
    await prisma.jobTaskLog.update({ where: { id: log.id }, data: { voidedAt: new Date() } }); // keep the timeline count below stable
  });
  it('timeline shows logs with names and minutes per task; the job never needs them', async () => {
    const r = await request(app).get(`/api/v1/jobs/${jobId}/tasks`).set(as(w.tokens.admin));
    expect(r.status).toBe(200);
    expect(r.body.logs.length).toBe(3);
    expect(r.body.minutesByTask.LOADING).toBeGreaterThanOrEqual(89);
    const emptyJob = await request(app).get(`/api/v1/jobs/${w.jobs.driversJob}/tasks`).set(as(w.tokens.admin));
    expect(emptyJob.body.logs).toEqual([]);
  });
});
