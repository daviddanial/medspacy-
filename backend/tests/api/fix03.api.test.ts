/** Fix 03 — booking by vehicle × morning/afternoon, heat map, day board, conflicts, release. */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
let truck2 = '';
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
// A far-future Ethiopian month so other tests never collide: Tir 2030 E.C.
const ET = { year: 2030, month: 5 };
const day = (d: number) => ({ ethiopian: { ...ET, day: d } });
const loc = (t: string, lat: number, lng: number) => ({ addressText: t, latitude: lat, longitude: lng, pinSource: 'MAP_PIN' });
const book = (vehicleId: string, d: number, parts: string[], extra: object = {}) => request(app).post('/api/v1/appointments').set(as(w.tokens.admin)).send({
  customerId: w.customerId, slot: { vehicleId, date: day(d), parts, ...extra },
  pickup: loc('Bole', 8.9957, 38.7896), destination: loc('CMC', 9.0216, 38.8423), estimatedPrice: '9000', acknowledgeWarnings: true,
});
const month = async () => (await request(app).get('/api/v1/availability/month').query({ calendar: 'ethiopian', ...ET }).set(as(w.tokens.admin))).body;

beforeAll(async () => {
  w = await seedTestWorld();
  // only the test trucks count: deactivate others created by earlier runs
  await prisma.vehicle.updateMany({ where: { id: { not: w.vehicleId } }, data: { isActive: false } });
  truck2 = (await prisma.vehicle.create({ data: { registrationNumber: `T2-${randomUUID().slice(0, 6)}`, name: 'Truck 2', type: 'ISUZU_NPR' } })).id;
});

describe('Fix 03 booking calendar', () => {
  let apptMorning = '';

  it('empty month: every day FREE with 2 trucks × 2 slots', async () => {
    const m = await month();
    expect(m.days).toHaveLength(30);
    expect(m.vehicles).toBe(2);
    expect(m.days.every((d: { level: string }) => d.level === 'FREE')).toBe(true);
    expect(m.days[0].capacity).toEqual({ MORNING: 2, AFTERNOON: 2 });
  });

  it('booking truck 1 morning -> appointment times come from the slot; day PARTIAL', async () => {
    const r = await book(w.vehicleId, 10, ['MORNING']);
    expect(r.status, JSON.stringify(r.body)).toBe(201);
    apptMorning = r.body.id;
    expect(r.body.schedule.localTime).toBe('07:00');
    const d = (await month()).days[9];
    expect(d).toMatchObject({ level: 'PARTIAL', free: { MORNING: 1, AFTERNOON: 2 } });
  });

  it('same truck same morning -> 409 SLOT_TAKEN with truck 2 suggested', async () => {
    const r = await book(w.vehicleId, 10, ['MORNING']);
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe('SLOT_TAKEN');
    expect(r.body.error.details.alternatives.map((a: { vehicleId: string }) => a.vehicleId)).toEqual([truck2]);
  });

  it('two dispatchers at the same time: the database lets only one win', async () => {
    const [a, b] = await Promise.all([book(truck2, 11, ['AFTERNOON']), book(truck2, 11, ['AFTERNOON'])]);
    expect([a.status, b.status].sort()).toEqual([201, 409]);
  });

  it('filling every slot makes the day FULL; the day board shows who has which truck', async () => {
    expect((await book(w.vehicleId, 10, ['AFTERNOON'])).status).toBe(201);
    expect((await book(truck2, 10, ['MORNING', 'AFTERNOON'])).status).toBe(201);
    const d = (await month()).days[9];
    expect(d).toMatchObject({ level: 'FULL', ratio: 1 });
    const board = await request(app).get('/api/v1/availability/day').query({ date: d.date }).set(as(w.tokens.admin));
    expect(board.body.vehicles).toHaveLength(2);
    const t1 = board.body.vehicles.find((v: { vehicleId: string }) => v.vehicleId === w.vehicleId);
    expect(t1.slots.MORNING).toMatchObject({ state: 'BOOKED', customer: 'Test Customer' });
  });

  it('cancelling frees the slot immediately (FULL -> PARTIAL)', async () => {
    const r = await request(app).post(`/api/v1/appointments/${apptMorning}/cancel`).set(as(w.tokens.admin)).send({ reason: 'Customer postponed' });
    expect(r.status).toBe(200);
    expect((await month()).days[9]).toMatchObject({ level: 'PARTIAL', free: { MORNING: 1, AFTERNOON: 0 } });
  });

  it('multi-day booking reserves both days; reschedule moves the slots', async () => {
    const r = await book(w.vehicleId, 20, ['MORNING', 'AFTERNOON'], { days: 2 });
    expect(r.status).toBe(201);
    let m = await month();
    expect(m.days[19].free).toEqual({ MORNING: 1, AFTERNOON: 1 });
    expect(m.days[20].free).toEqual({ MORNING: 1, AFTERNOON: 1 });
    const time = await request(app).post(`/api/v1/appointments/${r.body.id}/reschedule`).set(as(w.tokens.admin)).send({ when: { scheduledStart: new Date(Date.now() + 86400_000).toISOString() }, reason: 'x x x' });
    expect(time.body.error.code).toBe('USE_SLOT');
    const mv = await request(app).post(`/api/v1/appointments/${r.body.id}/reschedule`).set(as(w.tokens.admin))
      .send({ slot: { vehicleId: truck2, date: day(25), parts: ['MORNING'] }, reason: 'Customer asked' });
    expect(mv.status, JSON.stringify(mv.body)).toBe(200);
    m = await month();
    expect(m.days[19].level).toBe('FREE');
    expect(m.days[24].free).toEqual({ MORNING: 1, AFTERNOON: 2 });
  });

  it('maintenance block lowers capacity and refuses bookings on that truck', async () => {
    const date = (await month()).days[27].date;
    const blk = await request(app).post(`/api/v1/availability/vehicles/${truck2}/blocks`).set(as(w.tokens.admin)).send({ fromDate: date, toDate: date, reason: 'Engine service' });
    expect(blk.status).toBe(201);
    expect((await month()).days[27].capacity).toEqual({ MORNING: 1, AFTERNOON: 1 });
    const r = await book(truck2, 28, ['MORNING']);
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe('VEHICLE_BLOCKED');
  });

  it('a new truck adds capacity automatically', async () => {
    const before = (await month()).days[5].capacity.MORNING;
    const t3 = await prisma.vehicle.create({ data: { registrationNumber: `T3-${randomUUID().slice(0, 6)}`, name: 'Truck 3', type: 'PICKUP' } });
    expect((await month()).days[5].capacity.MORNING).toBe(before + 1);
    await prisma.vehicle.update({ where: { id: t3.id }, data: { isActive: false } });
  });

  it('drivers cannot see the fleet calendar', async () => {
    const r = await request(app).get('/api/v1/availability/month').query({ calendar: 'ethiopian', ...ET }).set(as(w.tokens.driver));
    expect(r.status).toBe(403);
  });
});
