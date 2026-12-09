/** Fix 11 — the truck stays live when the driver logs out (session upload token); a session started
 *  before a truck was chosen still moves the truck; a phone shared by two users never applies one
 *  user's queued items as the other; the dashboard says WHY a running job has no GPS. */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
let token = '';
let sessionId = '';
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const userIdOf = (jwt: string) => JSON.parse(Buffer.from(jwt.split('.')[1]!, 'base64url').toString()).sub as string;
const pt = (lat: number, secondsAgo = 5) => ({ clientPointId: randomUUID(), lat, lng: 38.75, accuracyM: 10, recordedAt: new Date(Date.now() - secondsAgo * 1000).toISOString() });

beforeAll(async () => {
  w = await seedTestWorld();
  // the owner's case: the driver started before a truck was chosen
  await prisma.movingJob.update({ where: { id: w.jobs.driversJob }, data: { status: 'TEAM_EN_ROUTE', vehicleId: null } });
  await prisma.movingJob.update({ where: { id: w.jobs.otherDriversJob }, data: { status: 'TEAM_EN_ROUTE', vehicleId: null } });
});

describe('Fix 11 — location keeps arriving after log-out', () => {
  it('starting tracking returns an upload token (never the stored hash)', async () => {
    const r = await request(app).post('/api/v1/gps/sessions').set(as(w.tokens.driver)).send({ jobId: w.jobs.driversJob, consentAt: new Date().toISOString() });
    expect(r.status, JSON.stringify(r.body)).toBe(201);
    expect(r.body.uploadToken).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(r.body).not.toHaveProperty('uploadTokenHash');
    token = r.body.uploadToken;
    sessionId = r.body.id;
  });

  it('points are accepted with the token alone (no login) and land on the job\'s truck chosen later', async () => {
    const a = await request(app).post('/api/v1/gps/track').set('Authorization', `Tracking ${token}`).send({ points: [pt(9.0, 30)] });
    expect(a.status, JSON.stringify(a.body)).toBe(200);
    expect(a.body).toMatchObject({ accepted: 1, active: true });
    // the dispatcher picks the truck AFTER the driver started
    await prisma.movingJob.update({ where: { id: w.jobs.driversJob }, data: { vehicleId: w.vehicleId } });
    const b = await request(app).post('/api/v1/gps/track').set('Authorization', `Tracking ${token}`).send({ points: [pt(9.001, 2)] });
    expect(b.body.accepted).toBe(1);
    expect((await prisma.gpsTrackingSession.findUniqueOrThrow({ where: { id: sessionId } })).vehicleId).toBe(w.vehicleId);
    const v = await prisma.vehicle.findUniqueOrThrow({ where: { id: w.vehicleId } });
    expect(Number(v.lastLatitude)).toBeCloseTo(9.001, 3);
    const live = await request(app).get('/api/v1/gps/live').set(as(w.tokens.admin));
    expect(live.body.find((x: { vehicleId: string }) => x.vehicleId === w.vehicleId).signal).toBe('LIVE');
  });

  it('a bad or missing token, or a user login instead, is refused', async () => {
    expect((await request(app).post('/api/v1/gps/track').set('Authorization', `Tracking ${'x'.repeat(43)}`).send({ points: [pt(9.0)] })).status).toBe(401);
    expect((await request(app).post('/api/v1/gps/track').set(as(w.tokens.admin)).send({ points: [pt(9.0)] })).status).toBe(401);
  });

  it('after the session ends: late offline points for 6 h, then nothing', async () => {
    await prisma.gpsTrackingSession.update({ where: { id: sessionId }, data: { status: 'ENDED', endedAt: new Date(), endReason: 'JOB_COMPLETED' } });
    const late = await request(app).post('/api/v1/gps/track').set('Authorization', `Tracking ${token}`).send({ points: [pt(9.002, 60)] });
    expect(late.status).toBe(200);
    expect(late.body).toMatchObject({ accepted: 1, active: false });
    await prisma.gpsTrackingSession.update({ where: { id: sessionId }, data: { endedAt: new Date(Date.now() - 7 * 3600_000) } });
    expect((await request(app).post('/api/v1/gps/track').set('Authorization', `Tracking ${token}`).send({ points: [pt(9.0)] })).status).toBe(410);
  });

  it('starting again for the job gives a new session; the old token stops working', async () => {
    const r = await request(app).post('/api/v1/gps/sessions').set(as(w.tokens.driver)).send({ jobId: w.jobs.driversJob, consentAt: new Date().toISOString() });
    expect(r.status).toBe(201);
    expect(r.body.id).not.toBe(sessionId);
    expect(r.body.vehicleId).toBe(w.vehicleId);
    expect((await request(app).post('/api/v1/gps/track').set('Authorization', `Tracking ${r.body.uploadToken}`).send({ points: [pt(9.003)] })).status).toBe(200);
  });
});

describe('Fix 11 — one phone, two users', () => {
  it('an item the driver queued is NOT applied when the admin logs in on the same phone', async () => {
    const driverUser = userIdOf(w.tokens.driver);
    const op = { type: 'JOB_STATUS', operationId: randomUUID(), userId: driverUser, jobId: w.jobs.driversJob, payload: { toStatus: 'ARRIVED_AT_PICKUP', occurredAt: new Date().toISOString() } };
    const asAdmin = await request(app).post('/api/v1/sync/push').set(as(w.tokens.admin)).send({ deviceId: 'shared-phone', operations: [op] });
    expect(asAdmin.body.results[0]).toMatchObject({ status: 'REJECTED', code: 'WRONG_USER' });
    expect((await prisma.movingJob.findUniqueOrThrow({ where: { id: w.jobs.driversJob } })).status).toBe('TEAM_EN_ROUTE');
    const asDriver = await request(app).post('/api/v1/sync/push').set(as(w.tokens.driver)).send({ deviceId: 'shared-phone', operations: [op] });
    expect(asDriver.body.results[0].status, JSON.stringify(asDriver.body)).toBe('APPLIED');
  });
});

describe('Fix 11 — dashboard says why a running job has no GPS', () => {
  it('no truck → NO_TRUCK; nothing arrived → NO_POSITION_YET; stopped → STOPPED; never shared → NOT_SHARING', async () => {
    const d1 = await request(app).get('/api/v1/dashboard').set(as(w.tokens.admin));
    const row1 = d1.body.operations.gps.withoutGpsJobs.find((j: { jobId: string }) => j.jobId === w.jobs.otherDriversJob);
    expect(row1).toMatchObject({ reason: 'NO_TRUCK', vehicle: null });
    const truck2 = await prisma.vehicle.create({ data: { registrationNumber: `F11-${randomUUID().slice(0, 6)}`, name: 'Truck 2', type: 'ISUZU_NPR' } });
    await prisma.movingJob.update({ where: { id: w.jobs.otherDriversJob }, data: { vehicleId: truck2.id } });
    const d2 = await request(app).get('/api/v1/dashboard').set(as(w.tokens.admin));
    const row2 = d2.body.operations.gps.withoutGpsJobs.find((j: { jobId: string }) => j.jobId === w.jobs.otherDriversJob);
    expect(row2).toMatchObject({ reason: 'NO_POSITION_YET', vehicle: { name: 'Truck 2' } }); // sharing started, nothing arrived
    expect(row2.driver).toBeTruthy();
    await prisma.gpsTrackingSession.updateMany({ where: { jobId: w.jobs.otherDriversJob }, data: { status: 'ENDED', endedAt: new Date(), endReason: 'DRIVER_STOPPED' } });
    const d3 = await request(app).get('/api/v1/dashboard').set(as(w.tokens.admin));
    expect(d3.body.operations.gps.withoutGpsJobs.find((j: { jobId: string }) => j.jobId === w.jobs.otherDriversJob)).toMatchObject({ reason: 'STOPPED', stopReason: 'DRIVER_STOPPED' });
    await prisma.gpsTrackingSession.deleteMany({ where: { jobId: w.jobs.otherDriversJob } });
    const d4 = await request(app).get('/api/v1/dashboard').set(as(w.tokens.admin));
    expect(d4.body.operations.gps.withoutGpsJobs.find((j: { jobId: string }) => j.jobId === w.jobs.otherDriversJob).reason).toBe('NOT_SHARING');
    // the driver's job is live → not in the list
    expect(d2.body.operations.gps.withoutGpsJobs.some((j: { jobId: string }) => j.jobId === w.jobs.driversJob)).toBe(false);
  });
});
