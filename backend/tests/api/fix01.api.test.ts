/**
 * Fix 01 — reproduces the field report:
 *  (1) dispatcher saw money figures on the dashboard,
 *  (2) "0 in progress" while jobs were running,
 *  (3) drivers could not finish jobs, so "Completed moves" stayed 0,
 *  (4) pickup/destination had no map pin.
 */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import jwt from 'jsonwebtoken';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
let dispatcherToken = '';
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const DEST = { latitude: 9.0107, longitude: 38.7613 };
const PICKUP = { latitude: 8.9957, longitude: 38.7896 };

beforeAll(async () => {
  w = await seedTestWorld();
  const role = await prisma.role.findUniqueOrThrow({ where: { code: 'DISPATCHER' } });
  const u = await prisma.user.create({ data: { username: `disp_${randomUUID().slice(0, 8)}`, passwordHash: 'x', roleId: role.id, mustChangePassword: false } });
  await prisma.employee.create({ data: { code: `T-${randomUUID().slice(0, 8)}`, userId: u.id, fullName: 'Test Dispatcher', phone: '+251911000099', primaryRole: 'SUPERVISOR' } });
  dispatcherToken = jwt.sign({ sub: u.id, role: 'DISPATCHER' }, process.env.JWT_ACCESS_SECRET!, { algorithm: 'HS256', expiresIn: '10m' });
});

describe('Fix 01', () => {
  let jobId = '';

  it('appointment requires a map pin for pickup and destination (free text alone is refused)', async () => {
    const base = { customerId: w.customerId, when: { scheduledStart: new Date(Date.now() + 3600_000).toISOString() }, estimatedPrice: '15000', acknowledgeWarnings: true };
    const noPin = await request(app).post('/api/v1/appointments').set(as(dispatcherToken))
      .send({ ...base, pickup: { addressText: 'Bole, near Edna Mall' }, destination: { addressText: 'Meskel Square' } });
    expect(noPin.status).toBe(422);
    const abroad = await request(app).post('/api/v1/appointments').set(as(dispatcherToken))
      .send({ ...base, pickup: { addressText: 'Bole', latitude: 51.5, longitude: -0.1, pinSource: 'MAP_PIN' }, destination: { addressText: 'Meskel Square', ...DEST, pinSource: 'MAP_PIN' } });
    expect(abroad.status).toBe(400);
    expect(abroad.body.error.code).toBe('INVALID_PIN');
    const ok = await request(app).post('/api/v1/appointments').set(as(dispatcherToken))
      .send({ ...base, pickup: { addressText: 'Bole, near Edna Mall', ...PICKUP, pinSource: 'SEARCH_RESULT' }, destination: { addressText: 'Meskel Square, blue gate', ...DEST, pinSource: 'MAP_PIN' } });
    expect(ok.status).toBe(201);
    const job = await request(app).post(`/api/v1/jobs/from-appointment/${ok.body.id}`).set(as(dispatcherToken)).send({});
    expect(job.status).toBe(201);
    jobId = job.body.id;
    await request(app).put(`/api/v1/jobs/${jobId}/vehicle`).set(as(dispatcherToken)).send({ vehicleId: w.vehicleId }).expect(200);
    await request(app).post(`/api/v1/jobs/${jobId}/assignments`).set(as(dispatcherToken)).send({ crew: [{ employeeId: w.employees.driver, role: 'DRIVER' }] }).expect(204);
  });

  it('dispatcher dashboard has operations but NO finance block; admin gets finance', async () => {
    const d = await request(app).get('/api/v1/dashboard').set(as(dispatcherToken));
    expect(d.status).toBe(200);
    expect(d.body.operations).toBeTruthy();
    expect(d.body.finance).toBeUndefined();
    expect(JSON.stringify(d.body)).not.toMatch(/netProfit|revenue|salaries/);
    const a = await request(app).get('/api/v1/dashboard').set(as(w.tokens.admin));
    expect(a.body.finance.profitLoss).toBeTruthy();
    const drv = await request(app).get('/api/v1/dashboard').set(as(w.tokens.driver));
    expect(drv.status).toBe(403);
  });

  it('"in progress" counts running jobs and equals the list it opens', async () => {
    const before = (await request(app).get('/api/v1/dashboard').set(as(dispatcherToken))).body.operations.jobs.inProgress.count;
    for (const s of ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION']) {
      const r = await request(app).post(`/api/v1/jobs/${jobId}/status`).set(as(w.tokens.driver)).send({ toStatus: s, occurredAt: new Date().toISOString(), operationId: randomUUID() });
      expect(r.status, s).toBe(200);
    }
    const d = (await request(app).get('/api/v1/dashboard').set(as(dispatcherToken))).body.operations.jobs;
    expect(d.inProgress.count).toBe(before + 1);
    const list = await request(app).get('/api/v1/jobs').query({ ...d.inProgress.list, pageSize: 100 }).set(as(dispatcherToken));
    expect(list.body.total).toBe(d.inProgress.count);
  });

  it('the plain status endpoint can no longer complete a job', async () => {
    const r = await request(app).post(`/api/v1/jobs/${jobId}/status`).set(as(w.tokens.driver)).send({ toStatus: 'COMPLETED', occurredAt: new Date().toISOString(), operationId: randomUUID() });
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe('USE_COMPLETION_ENDPOINT');
  });

  it('driver finishes with a map pin far from the destination -> awaiting confirmation with a flag', async () => {
    const now = new Date().toISOString();
    const r = await request(app).post(`/api/v1/jobs/${jobId}/completion`).set(as(w.tokens.driver)).send({
      operationId: randomUUID(), occurredAt: now,
      pin: { lat: 9.03, lng: 38.74, source: 'GPS_CONFIRMED' }, gpsFix: { lat: 9.03, lng: 38.74, accuracyM: 10, recordedAt: now },
      recipientName: 'Abebe', note: 'Customer asked to unload at their relative\'s house',
    });
    expect(r.status).toBe(201);
    expect(r.body.completion.flags).toEqual(['FAR_FROM_DESTINATION']);
    const d = (await request(app).get('/api/v1/dashboard').set(as(dispatcherToken))).body.operations.jobs;
    expect(d.awaitingConfirmation.count).toBeGreaterThanOrEqual(1);
    const queue = await request(app).get('/api/v1/completions/pending').set(as(dispatcherToken));
    expect(queue.body.find((q: { jobId: string }) => q.jobId === jobId).completion.distanceToDestinationM).toBeGreaterThan(2000);
  });

  it('driver cannot confirm; dispatcher cannot confirm "by map" when the pin is far; phone call + number works', async () => {
    const drv = await request(app).post(`/api/v1/jobs/${jobId}/completion/confirm`).set(as(w.tokens.driver)).send({ method: 'MAP_LOCATION_MATCH', operationId: randomUUID() });
    expect(drv.status).toBe(403);
    const map = await request(app).post(`/api/v1/jobs/${jobId}/completion/confirm`).set(as(dispatcherToken)).send({ method: 'MAP_LOCATION_MATCH', operationId: randomUUID() });
    expect(map.status).toBe(422);
    const phone = await request(app).post(`/api/v1/jobs/${jobId}/completion/confirm`).set(as(dispatcherToken))
      .send({ method: 'PHONE_CALL_CUSTOMER', calledNumber: '+251911111111', notes: 'Customer confirmed all items received', operationId: randomUUID() });
    expect(phone.status).toBe(200);
    expect(phone.body.job.status).toBe('COMPLETED');
    const row = await prisma.jobCompletion.findFirstOrThrow({ where: { jobId } });
    expect(row).toMatchObject({ status: 'CONFIRMED', confirmationMethod: 'PHONE_CALL_CUSTOMER', calledNumber: '+251911111111' });
  });

  it('completed moves today now counts it, and matches its list', async () => {
    const d = (await request(app).get('/api/v1/dashboard').set(as(dispatcherToken))).body.operations.completedMoves;
    expect(d.today.count).toBeGreaterThanOrEqual(1);
    const list = await request(app).get('/api/v1/jobs').query({ ...d.today.list, pageSize: 100 }).set(as(dispatcherToken));
    expect(list.body.total).toBe(d.today.count);
  });

  it('offline "Finish job" via sync is idempotent', async () => {
    // second job, finished through the outbox twice
    const j = await prisma.movingJob.findUniqueOrThrow({ where: { id: w.jobs.driversJob } });
    await prisma.movingJob.update({ where: { id: j.id }, data: { status: 'UNLOADING' } });
    const op = { type: 'JOB_COMPLETION', operationId: randomUUID(), jobId: j.id, payload: { occurredAt: new Date().toISOString(), pin: { lat: 9.01, lng: 38.76, source: 'MANUAL_ADJUSTED' }, gpsFix: null } };
    const a = await request(app).post('/api/v1/sync/push').set(as(w.tokens.driver)).send({ deviceId: 'd1', operations: [op] });
    const b = await request(app).post('/api/v1/sync/push').set(as(w.tokens.driver)).send({ deviceId: 'd1', operations: [op] });
    expect(a.body.results[0].status).toBe('APPLIED');
    expect(b.body.results[0].status).toBe('DUPLICATE');
    expect(await prisma.jobCompletion.count({ where: { jobId: j.id } })).toBe(1);
  });
});
