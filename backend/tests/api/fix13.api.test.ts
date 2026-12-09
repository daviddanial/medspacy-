/** Fix 13 — every booking goes to all drivers; the first to accept takes it. (Fix 14: on its day, once confirmed.) */
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';
import { offerClock } from '../../src/modules/driver-offers/driver-offers.js';
import { instantFromEthiopian } from '../../src/lib/ethiopian-calendar.js';

const app = createApp();
let w: TestWorld;
let truck2 = '';
let truck3 = '';
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const ET = { year: 2031, month: 6 }; // Yekatit 2031 E.C. — nobody else books there
/** Fix 14: drivers accept on the booking's day — the offers' clock is set to 06:00 Addis that day. */
const onDay = (d: number) => { const t = instantFromEthiopian({ ...ET, day: d }, 6, 0); offerClock.now = () => t; };
afterAll(() => { offerClock.now = () => new Date(); });
const loc = (t: string, lat: number, lng: number) => ({ addressText: t, latitude: lat, longitude: lng, pinSource: 'MAP_PIN' });
const book = (vehicleId: string, d: number, parts: string[]) => request(app).post('/api/v1/appointments').set(as(w.tokens.admin)).send({
  customerId: w.customerId, slot: { vehicleId, date: { ethiopian: { ...ET, day: d } }, parts },
  pickup: loc('KAS Tower', 8.9957, 38.7896), destination: loc('Bambis', 9.0216, 38.7623), estimatedPrice: '60000', acknowledgeWarnings: true,
});
const offers = async (token: string) => {
  const r = await request(app).get('/api/v1/driver/offers').set(as(token));
  expect(r.status, JSON.stringify(r.body)).toBe(200);
  return r.body.items as { kind: string; id: string; number: string; mine: boolean; confirmed: boolean; clash: string | null; vehicle: string | null; estimatedPrice?: unknown }[];
};
const accept = (token: string, id: string, kind = 'appointment') => request(app).post(`/api/v1/driver/offers/${kind}/${id}/accept`).set(as(token));
const myJobs = async (token: string) => (await request(app).get('/api/v1/jobs').query({ pageSize: 100 }).set(as(token))).body.items as { id: string; number: string; status: string }[];

beforeAll(async () => {
  w = await seedTestWorld();
  truck2 = (await prisma.vehicle.create({ data: { registrationNumber: `F13-${randomUUID().slice(0, 6)}`, name: 'Isuzu NPR 2', type: 'ISUZU_NPR' } })).id;
  truck3 = (await prisma.vehicle.create({ data: { registrationNumber: `F13b-${randomUUID().slice(0, 6)}`, name: 'Pickup 3', type: 'PICKUP' } })).id;
});

describe('Fix 13 — bookings are sent to every driver', () => {
  let apt19 = '', apt20 = '';

  it('two confirmed bookings (like APT-000019 / 000020) show for BOTH drivers, without price or phone', async () => {
    const a = await book(w.vehicleId, 8, ['MORNING']);
    const b = await book(truck2, 8, ['MORNING']);
    expect(a.status, JSON.stringify(a.body)).toBe(201);
    apt19 = a.body.id; apt20 = b.body.id;
    for (const id of [apt19, apt20]) expect((await request(app).post(`/api/v1/appointments/${id}/confirm`).set(as(w.tokens.admin))).status).toBe(200);
    onDay(8);
    for (const t of [w.tokens.driver, w.tokens.driver2]) {
      const mine = (await offers(t)).filter((o) => [apt19, apt20].includes(o.id));
      expect(mine).toHaveLength(2);
      expect(mine[0]).toMatchObject({ kind: 'APPOINTMENT', confirmed: true, mine: false, clash: null });
      expect(mine[0].vehicle).toMatch(/Morning$/);
      expect(JSON.stringify(mine)).not.toMatch(/60000|estimatedPrice|\+2519/);
    }
  });

  it('only drivers take bookings (office users / packers: 403)', async () => {
    expect((await request(app).get('/api/v1/driver/offers').set(as(w.tokens.admin))).status).toBe(403);
    expect((await request(app).get('/api/v1/driver/offers').set(as(w.tokens.packer))).status).toBe(403);
  });

  it('both drivers tap Accept at the same moment → exactly one gets it, the other is told', async () => {
    const [x, y] = await Promise.all([accept(w.tokens.driver, apt19), accept(w.tokens.driver2, apt19)]);
    const ok = [x, y].filter((r) => r.status === 200);
    const lost = [x, y].filter((r) => r.status === 409);
    expect(ok, JSON.stringify([x.body, y.body])).toHaveLength(1);
    expect(lost).toHaveLength(1);
    expect(lost[0]!.body.error.code).toBe('OFFER_TAKEN');
    expect(ok[0]!.body).toMatchObject({ state: 'JOB' }); // confirmed booking → a job at once
    const winner = ok[0] === x ? w.tokens.driver : w.tokens.driver2;
    const loser = ok[0] === x ? w.tokens.driver2 : w.tokens.driver;
    // the winner has it in My jobs (assigned, with the booking's truck); it is gone for the other driver
    const job = (await myJobs(winner)).find((j) => j.number === ok[0]!.body.jobNumber);
    expect(job?.status).toBe('ASSIGNED');
    expect((await offers(loser)).map((o) => o.id)).not.toContain(apt19);
    expect((await offers(winner)).map((o) => o.id)).not.toContain(apt19);
    // the same driver cannot take the other booking at the same time; the other driver can
    const other = (await offers(winner)).find((o) => o.id === apt20)!;
    expect(other.clash).toBe(ok[0]!.body.jobNumber);
    const r = await accept(winner, apt20);
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe('EMPLOYEE_SCHEDULE_CONFLICT');
    const r2 = await accept(loser, apt20);
    expect(r2.status, JSON.stringify(r2.body)).toBe(200);
    expect((await myJobs(loser)).map((j) => j.number)).toContain(r2.body.jobNumber);
  });

  it('the office calendar card says which driver took it', async () => {
    const appt = await prisma.appointment.findUniqueOrThrow({ where: { id: apt19 }, include: { slotBookings: true } });
    const date = appt.slotBookings[0]!.serviceDate.toISOString().slice(0, 10);
    const r = await request(app).get('/api/v1/availability/day').query({ date }).set(as(w.tokens.admin));
    const card = r.body.appointments.find((c: { id: string }) => c.id === apt19);
    expect(card.driver).toMatch(/^Test drv2?$/);
    expect(card.waitingForDriver).toBe(false);
  });

  it('Fix 14: a booking that is NOT confirmed is not sent; once the office confirms it, it is on its day', async () => {
    const r = await book(truck3, 15, ['AFTERNOON']);
    const id = r.body.id as string;
    onDay(15);
    const date = (await prisma.vehicleSlotBooking.findFirstOrThrow({ where: { appointmentId: id } })).serviceDate.toISOString().slice(0, 10);
    const card = async () => (await request(app).get('/api/v1/availability/day').query({ date }).set(as(w.tokens.admin))).body.appointments.find((c: { id: string }) => c.id === id);
    expect(await card()).toMatchObject({ driverOffer: 'NEEDS_CONFIRM', driver: null });
    expect((await offers(w.tokens.driver)).map((o) => o.id)).not.toContain(id);
    const a = await accept(w.tokens.driver, id);
    expect(a.status).toBe(409);
    expect(a.body.error.code).toBe('NOT_CONFIRMED');
    expect((await request(app).post(`/api/v1/appointments/${id}/confirm`).set(as(w.tokens.admin))).status).toBe(200);
    expect((await offers(w.tokens.driver)).find((o) => o.id === id)).toMatchObject({ confirmed: true, mine: false });
    const b = await accept(w.tokens.driver, id);
    expect(b.body).toMatchObject({ state: 'JOB' });
    expect((await myJobs(w.tokens.driver)).map((j) => j.number)).toContain(b.body.jobNumber);
    expect(await card()).toMatchObject({ driver: 'Test drv', driverOffer: 'TAKEN', waitingForDriver: false });
  });

  it('Give back before starting → offered to all drivers again; the other driver can take it', async () => {
    const r = await book(truck3, 20, ['MORNING']);
    const id = r.body.id as string;
    await request(app).post(`/api/v1/appointments/${id}/confirm`).set(as(w.tokens.admin));
    onDay(20);
    const a = await accept(w.tokens.driver, id);
    expect(a.status).toBe(200);
    const g = await request(app).post(`/api/v1/driver/offers/appointment/${id}/give-back`).set(as(w.tokens.driver));
    expect(g.status, JSON.stringify(g.body)).toBe(200);
    expect((await myJobs(w.tokens.driver)).map((j) => j.id)).not.toContain(a.body.jobId);
    const job = await prisma.movingJob.findUniqueOrThrow({ where: { id: a.body.jobId } });
    expect(job.status).toBe('CONFIRMED');
    // now it is a job without a driver → offered as a JOB to everybody
    const o = (await offers(w.tokens.driver2)).find((x) => x.id === a.body.jobId);
    expect(o).toMatchObject({ kind: 'JOB' });
    const b = await accept(w.tokens.driver2, a.body.jobId, 'job');
    expect(b.status, JSON.stringify(b.body)).toBe(200);
    expect((await myJobs(w.tokens.driver2)).find((j) => j.id === a.body.jobId)?.status).toBe('ASSIGNED');
    // somebody else's job cannot be given back; a started job cannot be given back
    expect((await request(app).post(`/api/v1/driver/offers/job/${a.body.jobId}/give-back`).set(as(w.tokens.driver))).body.error.code).toBe('NOT_YOURS');
    await prisma.movingJob.update({ where: { id: a.body.jobId }, data: { status: 'TEAM_EN_ROUTE' } });
    expect((await request(app).post(`/api/v1/driver/offers/job/${a.body.jobId}/give-back`).set(as(w.tokens.driver2))).body.error.code).toBe('ALREADY_STARTED');
  });

  it('cancelled bookings disappear for everybody; accepting one says it is gone', async () => {
    const r = await book(truck2, 25, ['AFTERNOON']);
    const id = r.body.id as string;
    await request(app).post(`/api/v1/appointments/${id}/confirm`).set(as(w.tokens.admin));
    onDay(25);
    expect((await offers(w.tokens.driver)).map((o) => o.id)).toContain(id);
    await request(app).post(`/api/v1/appointments/${id}/cancel`).set(as(w.tokens.admin)).send({ reason: 'customer cancelled' });
    expect((await offers(w.tokens.driver)).map((o) => o.id)).not.toContain(id);
    expect((await accept(w.tokens.driver, id)).body.error.code).toBe('OFFER_GONE');
  });
});
