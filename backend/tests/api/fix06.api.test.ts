/**
 * Fix 06 — the calendar shows EVERY appointment of the day (also those without a truck slot), the
 * cards come with the day board, and a slot-less appointment can be put on a truck.
 */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const ET = { year: 2100 + Math.floor(Math.random() * 90), month: 3 }; // a far-future Hidar, unique per run
const loc = (t: string, lat: number, lng: number) => ({ addressText: t, latitude: lat, longitude: lng, pinSource: 'MAP_PIN' });
const body = (extra: object) => ({ customerId: w.customerId, pickup: loc('Summit', 9.0, 38.85), destination: loc('Gerji', 8.99, 38.80), estimatedPrice: '15000', acknowledgeWarnings: true, ...extra });
let date = '';
let plain = '', cancelled = '';

beforeAll(async () => {
  w = await seedTestWorld();
  await prisma.vehicle.updateMany({ where: { id: { not: w.vehicleId } }, data: { isActive: false } });
  // "shhhjj" case: created with a plain time (09:00), no truck
  const a = await request(app).post('/api/v1/appointments').set(as(w.tokens.admin)).send(body({ when: { ethiopian: { ...ET, day: 12 }, localTime: '09:00' }, durationHours: 3 }));
  expect(a.status, JSON.stringify(a.body)).toBe(201);
  plain = a.body.id;
  date = a.body.schedule.gregorian ?? a.body.schedule.date ?? new Date(new Date(a.body.scheduledStart).getTime() + 3 * 3600_000).toISOString().slice(0, 10);
  const c = await request(app).post('/api/v1/appointments').set(as(w.tokens.admin)).send(body({ when: { ethiopian: { ...ET, day: 12 }, localTime: '10:00' } }));
  cancelled = c.body.id;
  await request(app).post(`/api/v1/appointments/${cancelled}/cancel`).set(as(w.tokens.admin)).send({ reason: 'customer changed mind' });
});

const dayBoard = async () => (await request(app).get('/api/v1/availability/day').query({ date }).set(as(w.tokens.admin))).body;
const monthDay = async () => (await request(app).get('/api/v1/availability/month').query({ calendar: 'ethiopian', ...ET }).set(as(w.tokens.admin))).body.days[11];

describe('Fix 06 — calendar ↔ appointments', () => {
  it('a slot-less PENDING appointment now shows on the month and in the day cards', async () => {
    const m = await monthDay();
    expect(m.date).toBe(date);
    expect(m.appointments).toEqual({ total: 1, waiting: 1, needsTruck: 1 }); // cancelled one not counted
    const b = await dayBoard();
    expect(b.appointments.map((x: { id: string }) => x.id)).toEqual([plain, cancelled]); // cancelled last
    const card = b.appointments[0];
    expect(card).toMatchObject({ status: 'PENDING', needsTruck: true, trucks: [], pickup: 'Summit', destination: 'Gerji', estimatedPrice: '15000.00' });
    expect(card.actions).toEqual({ confirm: true, assignTruck: true, openJob: false, edit: true, delete: true }); // Fix 14: Edit / Delete
    expect(card.schedule.localTime).toBe('09:00');
    expect(card.suggestedParts).toEqual(['MORNING']);
    expect(b.appointments[1].actions.assignTruck).toBe(false);
  });

  it('assign truck keeps the 09:00 time, books the morning slot, and the card shows the truck', async () => {
    const r = await request(app).post(`/api/v1/appointments/${plain}/assign-truck`).set(as(w.tokens.admin)).send({ vehicleId: w.vehicleId });
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body.schedule.localTime).toBe('09:00');
    const b = await dayBoard();
    const v = b.vehicles.find((x: { vehicleId: string }) => x.vehicleId === w.vehicleId);
    expect(v.slots.MORNING).toMatchObject({ state: 'BOOKED', appointmentId: plain });
    expect(b.appointments[0]).toMatchObject({ needsTruck: false, trucks: [{ vehicleId: w.vehicleId, part: 'MORNING' }] }); // 09:00–12:00 → morning only
    expect((await monthDay()).appointments.needsTruck).toBe(0);
    expect((await monthDay()).level).toBe('PARTIAL');
  });

  it('assigning again is refused; confirm works and is idempotent', async () => {
    expect((await request(app).post(`/api/v1/appointments/${plain}/assign-truck`).set(as(w.tokens.admin)).send({ vehicleId: w.vehicleId })).status).toBe(409);
    const c = await request(app).post(`/api/v1/appointments/${plain}/confirm`).set(as(w.tokens.admin)).send({});
    expect(c.body.status).toBe('CONFIRMED');
    expect((await request(app).post(`/api/v1/appointments/${plain}/confirm`).set(as(w.tokens.admin)).send({})).status).toBe(200);
    expect((await dayBoard()).appointments[0].actions.confirm).toBe(false);
    expect((await request(app).post(`/api/v1/appointments/${cancelled}/confirm`).set(as(w.tokens.admin)).send({})).status).toBe(409);
  });

  it('field staff cannot read the board', async () => {
    expect((await request(app).get('/api/v1/availability/day').query({ date }).set(as(w.tokens.packer))).status).toBe(403);
  });
});
