/** Fix 09 — driver can start a confirmed job and finish from any started step; job list has addresses;
 *  driver records fuel / engine oil / repair for the truck they drive. */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
let otherTruck = '';
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const cat = (code: string) => w.categories[code]!;

beforeAll(async () => {
  w = await seedTestWorld();
  // Fix 10 — a confirmed job must carry its truck before the driver can start.
  await prisma.movingJob.update({ where: { id: w.jobs.driversJob }, data: { status: 'CONFIRMED', vehicleId: w.vehicleId } });
  await prisma.location.updateMany({ where: { id: (await prisma.movingJob.findUniqueOrThrow({ where: { id: w.jobs.driversJob } })).pickupLocationId }, data: { addressText: 'Bole, near Edna Mall', latitude: 8.9955, longitude: 38.7895 } });
  otherTruck = (await prisma.vehicle.create({ data: { registrationNumber: `T9-${randomUUID().slice(0, 6)}`, name: 'Not yours', type: 'ISUZU_NPR' } })).id;
});

describe('Fix 09 — driver workflow', () => {
  it('My jobs list carries the pickup and destination addresses', async () => {
    const r = await request(app).get('/api/v1/jobs').query({ pageSize: 50 }).set(as(w.tokens.driver));
    const job = r.body.items.find((j: { id: string }) => j.id === w.jobs.driversJob);
    expect(job.pickup).toMatchObject({ addressText: 'Bole, near Edna Mall', latitude: 8.9955 });
    expect(job.destination.addressText).toBe('Piassa');
  });
  it('an assigned driver can start a CONFIRMED job, and finish it from any started step (flagged)', async () => {
    const s = await request(app).post(`/api/v1/jobs/${w.jobs.driversJob}/status`).set(as(w.tokens.driver)).send({ toStatus: 'TEAM_EN_ROUTE', occurredAt: new Date().toISOString(), operationId: randomUUID() });
    expect(s.status, JSON.stringify(s.body)).toBe(200);
    expect(s.body.job.status).toBe('TEAM_EN_ROUTE');
    const f = await request(app).post(`/api/v1/jobs/${w.jobs.driversJob}/completion`).set(as(w.tokens.driver)).send({
      operationId: randomUUID(), occurredAt: new Date().toISOString(), pin: { lat: 9.03, lng: 38.75, source: 'GPS_CONFIRMED' },
      gpsFix: { lat: 9.03, lng: 38.75, accuracyM: 12, recordedAt: new Date().toISOString() },
    });
    expect(f.status, JSON.stringify(f.body)).toBe(201);
    const c = await prisma.jobCompletion.findFirstOrThrow({ where: { jobId: w.jobs.driversJob }, orderBy: { createdAt: 'desc' } });
    expect(c.flags).toContain('STEPS_SKIPPED');
    expect((await prisma.movingJob.findUniqueOrThrow({ where: { id: w.jobs.driversJob } })).status).toBe('PENDING_APPROVAL');
  });
  it('a driver still cannot start someone else\'s job', async () => {
    const r = await request(app).post(`/api/v1/jobs/${w.jobs.otherDriversJob}/status`).set(as(w.tokens.driver)).send({ toStatus: 'TEAM_EN_ROUTE', occurredAt: new Date().toISOString(), operationId: randomUUID() });
    expect([403, 404]).toContain(r.status);
  });
});

describe('Fix 09 — driver records fuel / engine oil / repair', () => {
  beforeAll(async () => {
    await prisma.movingJob.update({ where: { id: w.jobs.driversJob }, data: { vehicleId: w.vehicleId } }); // the truck he drives today
  });
  it('the form offers only Fuel, Vehicle repair and Engine oil, and only his truck', async () => {
    const r = await request(app).get('/api/v1/ledger/form-options').set(as(w.tokens.driver));
    expect(r.status).toBe(200);
    expect(r.body.categories.map((c: { code: string }) => c.code)).toEqual(['FUEL_DAILY', 'VEHICLE_REPAIR', 'ENGINE_OIL']);
    expect(r.body.vehicles.map((v: { id: string }) => v.id)).toEqual([w.vehicleId]);
    expect(r.body.can).toMatchObject({ vehicleExpense: true, income: false, salary: false });
  });
  it('records fuel (amount only) and engine oil for his truck → waiting for approval; photo allowed', async () => {
    const fuel = await request(app).post('/api/v1/expenses').set(as(w.tokens.driver)).send({ categoryId: cat('FUEL_DAILY'), amount: '2500', expenseDate: '2031-03-10', paymentMethod: 'CASH', vehicleId: w.vehicleId, operationId: randomUUID() });
    expect(fuel.status, JSON.stringify(fuel.body)).toBe(201);
    expect(fuel.body.status).toBe('PENDING');
    const oil = await request(app).post('/api/v1/expenses').set(as(w.tokens.driver)).send({ categoryId: cat('ENGINE_OIL'), amount: '1800', expenseDate: '2031-03-10', paymentMethod: 'CASH', vehicleId: w.vehicleId, description: '10W-40, 8 L', operationId: randomUUID() });
    expect(oil.status, JSON.stringify(oil.body)).toBe(201);
    process.env.STORAGE_LOCAL_DIR = process.env.STORAGE_LOCAL_DIR ?? '/tmp/fix09-receipts';
    const photo = await request(app).post('/api/v1/receipts').set(as(w.tokens.driver)).field('ownerType', 'EXPENSE').field('ownerId', fuel.body.id).attach('file', Buffer.from([0xff, 0xd8, 0xff, 0xe0, 7, 7, 7]), 'r.jpg');
    expect(photo.status, JSON.stringify(photo.body)).toBe(201);
    const mine = (await request(app).get('/api/v1/expenses/mine').set(as(w.tokens.driver))).body;
    expect(mine.slice(0, 2).map((e: { category: string; status: string }) => `${e.category}:${e.status}`)).toEqual(['Engine oil:PENDING', 'Fuel (job):PENDING']);
    expect(mine.find((e: { id: string }) => e.id === fuel.body.id).receipts).toBe(1);
  });
  it('not for another truck, and not other categories', async () => {
    expect((await request(app).post('/api/v1/expenses').set(as(w.tokens.driver)).send({ categoryId: cat('VEHICLE_REPAIR'), amount: '900', expenseDate: '2031-03-10', paymentMethod: 'CASH', vehicleId: otherTruck, operationId: randomUUID() })).status).toBe(403);
    expect((await request(app).post('/api/v1/expenses').set(as(w.tokens.driver)).send({ categoryId: cat('HOUSE_RENT'), amount: '900', expenseDate: '2031-03-10', paymentMethod: 'CASH', operationId: randomUUID() })).status).toBe(403);
    expect((await request(app).get('/api/v1/ledger/entries').query({ kind: 'expense', year: 2031, month: 3 }).set(as(w.tokens.driver))).status).toBe(403); // no company ledger for drivers
  });
});
