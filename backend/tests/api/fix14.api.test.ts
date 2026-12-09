/**
 * Fix 14 — (1) a driver accepts a booking on ITS DAY only (and only once confirmed);
 *          (2) the office opens a booking and edits it (another day, truck, price, name, phone,
 *              places, notes) or deletes it.
 */
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';
import { offerClock } from '../../src/modules/driver-offers/driver-offers.js';
import { instantFromEthiopian, toGregorian } from '../../src/lib/ethiopian-calendar.js';

const app = createApp();
let w: TestWorld;
let customerId = '';
let truckA = '';
let truckB = '';
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const ET = { year: 2031, month: 7 }; // Megabit 2031 E.C. — nobody else books there
const onDay = (d: number) => { const t = instantFromEthiopian({ ...ET, day: d }, 6, 0); offerClock.now = () => t; };
const ymd = (d: number) => { const g = toGregorian({ ...ET, day: d }); return `${g.year}-${String(g.month).padStart(2, '0')}-${String(g.day).padStart(2, '0')}`; };
const loc = (t: string, lat: number, lng: number) => ({ addressText: t, latitude: lat, longitude: lng, pinSource: 'MAP_PIN' });
const book = async (vehicleId: string, d: number, parts: string[], confirm = true) => {
  const r = await request(app).post('/api/v1/appointments').set(as(w.tokens.admin)).send({
    customerId, slot: { vehicleId, date: { ethiopian: { ...ET, day: d } }, parts },
    pickup: loc('KAS Tower', 8.9957, 38.7896), destination: loc('Bambis', 9.0216, 38.7623), estimatedPrice: '45000', acknowledgeWarnings: true,
  });
  expect(r.status, JSON.stringify(r.body)).toBe(201);
  if (confirm) expect((await request(app).post(`/api/v1/appointments/${r.body.id}/confirm`).set(as(w.tokens.admin))).status).toBe(200);
  return r.body as { id: string; number: string };
};
const offers = async (token: string) => ((await request(app).get('/api/v1/driver/offers').set(as(token))).body.items as { id: string; kind: string }[]).map((o) => o.id);
const accept = (token: string, id: string, kind = 'appointment') => request(app).post(`/api/v1/driver/offers/${kind}/${id}/accept`).set(as(token));
const edit = (id: string, body: object, token = w.tokens.admin) => request(app).patch(`/api/v1/appointments/${id}`).set(as(token)).send(body);
const del = (id: string, reason = 'customer cancelled the move', token = w.tokens.admin) => request(app).delete(`/api/v1/appointments/${id}`).set(as(token)).send({ reason });
const day = async (d: number) => (await request(app).get('/api/v1/availability/day').query({ date: ymd(d) }).set(as(w.tokens.admin))).body;
const card = async (d: number, id: string) => (await day(d)).appointments.find((c: { id: string }) => c.id === id);
const slotOf = async (d: number, vehicleId: string, part: 'MORNING' | 'AFTERNOON') => (await day(d)).vehicles.find((v: { vehicleId: string }) => v.vehicleId === vehicleId).slots[part].state as string;
const myJobs = async (token: string) => ((await request(app).get('/api/v1/jobs').query({ pageSize: 100 }).set(as(token))).body.items as { id: string; status: string }[]);

beforeAll(async () => {
  w = await seedTestWorld();
  customerId = (await prisma.customer.create({ data: { code: `F14-${randomUUID().slice(0, 6)}`, fullName: 'Beti', primaryPhone: '+251922222222', customerType: 'RESIDENTIAL' } })).id;
  truckA = (await prisma.vehicle.create({ data: { registrationNumber: `F14A-${randomUUID().slice(0, 6)}`, name: 'Isuzu NPR 2', type: 'ISUZU_NPR' } })).id;
  truckB = (await prisma.vehicle.create({ data: { registrationNumber: `F14B-${randomUUID().slice(0, 6)}`, name: 'Isuzu FSR 1', type: 'ISUZU_FSR' } })).id;
});
afterAll(() => { offerClock.now = () => new Date(); });

describe('Fix 14 — drivers accept a booking on its day only', () => {
  it('the day before: not on the drivers\' phones, Accept is refused with the date; on the day: offered and accepted', async () => {
    const a = await book(truckA, 10, ['MORNING']);
    expect(await card(10, a.id)).toMatchObject({ driverOffer: 'ON_ITS_DAY', waitingForDriver: false });
    onDay(9);
    expect(await offers(w.tokens.driver)).not.toContain(a.id);
    const early = await accept(w.tokens.driver, a.id);
    expect(early.status).toBe(409);
    expect(early.body.error.code).toBe('NOT_TODAY');
    expect(early.body.error.message).toContain(ymd(10));
    onDay(11); // the day after: gone too
    expect(await offers(w.tokens.driver)).not.toContain(a.id);
    onDay(10);
    expect(await offers(w.tokens.driver)).toContain(a.id);
    expect(await offers(w.tokens.driver2)).toContain(a.id);
    const ok = await accept(w.tokens.driver, a.id);
    expect(ok.status, JSON.stringify(ok.body)).toBe(200);
    expect(ok.body.state).toBe('JOB');
  });

  it('a job without a driver is offered on its day only', async () => {
    const a = await book(truckB, 10, ['AFTERNOON']);
    const j = await request(app).post(`/api/v1/jobs/from-appointment/${a.id}`).set(as(w.tokens.admin)).send({});
    expect(j.status, JSON.stringify(j.body)).toBe(201);
    onDay(9);
    expect(await offers(w.tokens.driver2)).not.toContain(j.body.id);
    expect((await accept(w.tokens.driver2, j.body.id, 'job')).body.error.code).toBe('NOT_TODAY');
    onDay(10);
    expect(await offers(w.tokens.driver2)).toContain(j.body.id);
    expect((await accept(w.tokens.driver2, j.body.id, 'job')).status).toBe(200);
  });
});

describe('Fix 14 — the office edits a booking', () => {
  it('opens it: current values for the Edit screen (office only)', async () => {
    const a = await book(truckA, 3, ['AFTERNOON'], false);
    const r = await request(app).get(`/api/v1/appointments/${a.id}`).set(as(w.tokens.admin));
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body).toMatchObject({
      number: a.number, status: 'PENDING', estimatedPrice: '45000.00', customer: { fullName: 'Beti', primaryPhone: '+251922222222' },
      pickup: { addressText: 'KAS Tower' }, slot: { vehicleId: truckA, date: ymd(3), parts: ['AFTERNOON'], days: 1 }, canEdit: true, canDelete: true, job: null,
    });
    expect(r.body.pickup.latitude).toBeCloseTo(8.9957, 3);
    expect((await request(app).get(`/api/v1/appointments/${a.id}`).set(as(w.tokens.driver))).status).toBe(403);
  });

  it('price, customer name and phone, pickup and notes', async () => {
    const a = await book(truckA, 4, ['MORNING'], false);
    const r = await edit(a.id, { estimatedPrice: '52000', customerName: 'Beti Alemu', customerPhone: '0933 44 55 66', pickup: loc('Bole Medhanialem', 8.995, 38.79), notes: '3rd floor, no lift' });
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    const c = await card(4, a.id);
    expect(c).toMatchObject({ customer: 'Beti Alemu', phone: '+251933445566', estimatedPrice: '52000.00', pickup: 'Bole Medhanialem', status: 'PENDING' });
    expect((await prisma.appointment.findUniqueOrThrow({ where: { id: a.id } })).notes).toBe('3rd floor, no lift');
    // the customer record itself was corrected
    expect(await prisma.customer.findUniqueOrThrow({ where: { id: customerId } })).toMatchObject({ fullName: 'Beti Alemu', primaryPhone: '+251933445566' });
  });

  it('refuses bad input and non-office users', async () => {
    const a = await book(truckA, 5, ['MORNING'], false);
    expect((await edit(a.id, {})).status).toBe(422);
    expect((await edit(a.id, { estimatedPrice: '0' })).status).toBe(422);
    expect((await edit(a.id, { customerPhone: '12345' })).status).toBe(422);
    for (const t of [w.tokens.driver, w.tokens.packer, w.tokens.supervisor]) expect((await edit(a.id, { estimatedPrice: '1000' }, t)).status).toBe(403);
    for (const t of [w.tokens.driver, w.tokens.supervisor]) expect((await del(a.id, 'nope nope', t)).status).toBe(403);
  });

  it('moved to another day and truck: old slot free, new slot booked, stays confirmed when the customer agreed', async () => {
    const a = await book(truckA, 6, ['MORNING']);
    const r = await edit(a.id, { slot: { vehicleId: truckB, date: ymd(7), parts: ['AFTERNOON'], days: 1 }, confirmed: true, reason: 'customer asked' });
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body.schedule.gregorian).toBe(ymd(7));
    expect(r.body.status).toBe('CONFIRMED');
    expect(await slotOf(6, truckA, 'MORNING')).toBe('FREE');
    expect(await slotOf(7, truckB, 'AFTERNOON')).toBe('BOOKED');
    expect(await card(6, a.id)).toBeUndefined();
    expect(await card(7, a.id)).toMatchObject({ status: 'CONFIRMED' });
    // without the customer's agreement it waits for Confirm again
    const r2 = await edit(a.id, { slot: { vehicleId: truckB, date: ymd(8), parts: ['AFTERNOON'], days: 1 }, confirmed: false });
    expect(r2.body.status).toBe('RESCHEDULED');
    // a slot that is taken is refused, nothing changes
    const other = await book(truckA, 8, ['MORNING'], false);
    const r3 = await edit(a.id, { slot: { vehicleId: truckA, date: ymd(8), parts: ['MORNING'], days: 1 } });
    expect(r3.status).toBe(409);
    expect(r3.body.error.code).toBe('SLOT_TAKEN');
    expect(await slotOf(8, truckB, 'AFTERNOON')).toBe('BOOKED');
    expect(other.number).toMatch(/^APT-/);
  });

  it('accepted today, then moved to another day: the driver loses it, it is offered on the new day', async () => {
    const a = await book(truckA, 12, ['MORNING']);
    onDay(12);
    const acc = await accept(w.tokens.driver, a.id);
    expect(acc.body.state).toBe('JOB');
    expect((await myJobs(w.tokens.driver)).find((j) => j.id === acc.body.jobId)?.status).toBe('ASSIGNED');
    const r = await edit(a.id, { slot: { vehicleId: truckA, date: ymd(14), parts: ['MORNING'], days: 1 }, estimatedPrice: '47000' });
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body).toMatchObject({ driverReleased: true, job: { id: acc.body.jobId } });
    const job = await prisma.movingJob.findUniqueOrThrow({ where: { id: acc.body.jobId } });
    expect(job.status).toBe('CONFIRMED');
    expect(job.agreedPrice.toString()).toBe('47000');
    expect(job.scheduledStart.toISOString()).toBe(r.body.scheduledStart);
    expect((await myJobs(w.tokens.driver)).map((j) => j.id)).not.toContain(acc.body.jobId);
    expect(await slotOf(12, truckA, 'MORNING')).toBe('FREE');
    expect(await card(14, a.id)).toMatchObject({ driver: null, driverOffer: 'ON_ITS_DAY' });
    expect(await offers(w.tokens.driver2)).not.toContain(acc.body.jobId); // still day 12
    onDay(14);
    expect(await offers(w.tokens.driver2)).toContain(acc.body.jobId);
    expect((await accept(w.tokens.driver2, acc.body.jobId, 'job')).status).toBe(200);
  });

  it('accepted, then moved to the afternoon of the SAME day: the driver keeps it', async () => {
    const a = await book(truckB, 16, ['MORNING']);
    onDay(16);
    const acc = await accept(w.tokens.driver, a.id);
    const r = await edit(a.id, { slot: { vehicleId: truckB, date: ymd(16), parts: ['AFTERNOON'], days: 1 } });
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body.driverReleased).toBe(false);
    expect((await myJobs(w.tokens.driver)).find((j) => j.id === acc.body.jobId)?.status).toBe('ASSIGNED');
    const asg = await prisma.jobAssignment.findFirstOrThrow({ where: { jobId: acc.body.jobId, role: 'DRIVER' } });
    expect(asg.windowStart.toISOString()).toBe(r.body.scheduledStart);
  });
});

describe('Fix 14 — the office deletes a booking', () => {
  it('gone from the calendar and from the drivers, truck free; deleting again is harmless', async () => {
    const a = await book(truckA, 18, ['AFTERNOON']);
    onDay(18);
    expect(await offers(w.tokens.driver)).toContain(a.id);
    const r = await del(a.id);
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body).toMatchObject({ deleted: true, number: a.number });
    expect(await card(18, a.id)).toBeUndefined();
    expect(await slotOf(18, truckA, 'AFTERNOON')).toBe('FREE');
    expect(await offers(w.tokens.driver)).not.toContain(a.id);
    expect((await request(app).get(`/api/v1/appointments/${a.id}`).set(as(w.tokens.admin))).status).toBe(404);
    expect((await accept(w.tokens.driver, a.id)).status).toBe(404);
    expect((await del(a.id)).status).toBe(200);
    expect((await edit(a.id, { estimatedPrice: '100' })).status).toBe(404);
    expect((await del(randomUUID(), 'x')).status).toBe(422); // reason too short
  });

  it('a booking a driver already accepted (not started): the job is cancelled with it and leaves his list', async () => {
    const a = await book(truckB, 20, ['MORNING']);
    onDay(20);
    const acc = await accept(w.tokens.driver, a.id);
    expect((await del(a.id)).status).toBe(200);
    const job = await prisma.movingJob.findUniqueOrThrow({ where: { id: acc.body.jobId } });
    expect(job.status).toBe('CANCELLED');
    expect((await myJobs(w.tokens.driver)).map((j) => j.id)).not.toContain(acc.body.jobId);
    expect(await slotOf(20, truckB, 'MORNING')).toBe('FREE');
  });

  it('refused once the move started (edit too), or when money was received for it', async () => {
    const a = await book(truckA, 22, ['MORNING']);
    onDay(22);
    const acc = await accept(w.tokens.driver, a.id);
    await prisma.movingJob.update({ where: { id: acc.body.jobId }, data: { status: 'TEAM_EN_ROUTE' } });
    expect((await del(a.id)).body.error.code).toBe('ALREADY_STARTED');
    expect((await edit(a.id, { estimatedPrice: '1000' })).body.error.code).toBe('ALREADY_STARTED');
    const g = await request(app).get(`/api/v1/appointments/${a.id}`).set(as(w.tokens.admin));
    expect(g.body).toMatchObject({ canEdit: false, canDelete: false });
    expect((await card(22, a.id)).actions).toMatchObject({ edit: false, delete: false });

    const b = await book(truckA, 24, ['MORNING'], false);
    const admin = await prisma.user.findFirstOrThrow();
    await prisma.payment.create({ data: { customerId, appointmentId: b.id, type: 'ADVANCE', method: 'CASH', amount: '5000', receivedAt: new Date(), receivedById: admin.id } });
    const r = await del(b.id);
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe('HAS_PAYMENTS');
    expect((await card(24, b.id)).actions).toMatchObject({ edit: true, delete: true }); // still editable (e.g. move it)
  });
});
