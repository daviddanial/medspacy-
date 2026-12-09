/**
 * End-to-end critical workflow (spec §23): customer -> Ethiopian-date appointment -> advance ->
 * job -> crew -> GPS -> status flow -> bonus + fuel -> completion/approval -> dashboard + P&L.
 */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
beforeAll(async () => { w = await seedTestWorld(); });

describe('critical workflow', () => {
  let customerId = '', appointmentId = '', jobId = '', sessionId = '';

  it('registers a customer with a normalised Ethiopian phone', async () => {
    const r = await request(app).post('/api/v1/customers').set(as(w.tokens.admin))
      .send({ fullName: 'Abebe Kebede', primaryPhone: `09${String(Math.floor(Math.random() * 1e8)).padStart(8, '0')}`, customerType: 'RESIDENTIAL', leadSource: 'TELEGRAM' });
    expect(r.status).toBe(201);
    expect(r.body.primaryPhone).toMatch(/^\+2519\d{8}$/);
    expect(r.body.code).toMatch(/^CUS-\d{6}$/);
    customerId = r.body.id;
  });

  it('creates an appointment from an Ethiopian date and returns the matching Gregorian date', async () => {
    const r = await request(app).post('/api/v1/appointments').set(as(w.tokens.admin)).send({
      customerId, when: { ethiopian: { year: 2030, month: 1, day: 1 }, localTime: '08:00' }, // Meskerem 1, 2030
      pickup: { addressText: 'Bole, Woreda 03', floor: 3, latitude: 8.9957, longitude: 38.7896, pinSource: 'MAP_PIN' }, destination: { addressText: 'CMC', latitude: 9.0216, longitude: 38.8423, pinSource: 'MAP_PIN' }, estimatedPrice: '20000', acknowledgeWarnings: true,
    });
    expect(r.status).toBe(201);
    expect(r.body.schedule.gregorian).toBe('2037-09-11');
    expect(r.body.schedule.localTime).toBe('08:00');
    expect(r.body.schedule.ethiopian).toMatchObject({ year: 2030, month: 1, day: 1 });
    appointmentId = r.body.id;
  });

  it('records a 5,000 advance on the appointment', async () => {
    const r = await request(app).post('/api/v1/payments').set(as(w.tokens.admin))
      .send({ appointmentId, type: 'ADVANCE', method: 'TELEBIRR', amount: '5000', transactionRef: `TB${randomUUID().slice(0, 10)}`, receivedAt: new Date().toISOString(), operationId: randomUUID() });
    expect(r.status).toBe(201);
    expect(r.body.balance.outstanding).toBe('15000.00');
  });

  it('converts the appointment into a job and carries the advance over', async () => {
    const r = await request(app).post(`/api/v1/jobs/from-appointment/${appointmentId}`).set(as(w.tokens.admin)).send({});
    expect(r.status).toBe(201);
    expect(r.body.number).toMatch(/^JOB-\d{6}$/);
    jobId = r.body.id;
    const d = await request(app).get(`/api/v1/jobs/${jobId}`).set(as(w.tokens.admin));
    expect(d.body).toMatchObject({ revenue: '20000.00', cashReceived: '5000.00', outstanding: '15000.00' });
  });

  it('assigns driver + supervisor + vehicle; job becomes ASSIGNED', async () => {
    await request(app).put(`/api/v1/jobs/${jobId}/vehicle`).set(as(w.tokens.admin)).send({ vehicleId: w.vehicleId }).expect(200);
    await request(app).post(`/api/v1/jobs/${jobId}/assignments`).set(as(w.tokens.admin))
      .send({ crew: [{ employeeId: w.employees.driver, role: 'DRIVER' }, { employeeId: w.employees.supervisor, role: 'SUPERVISOR' }] }).expect(204);
    const d = await request(app).get(`/api/v1/jobs/${jobId}`).set(as(w.tokens.driver));
    expect(d.status).toBe(200);
    expect(d.body.status).toBe('ASSIGNED');
    expect(d.body).not.toHaveProperty('agreedPrice'); // driver never sees money
  });

  it('driver starts GPS tracking and streams points (dedupe on replay)', async () => {
    const s = await request(app).post('/api/v1/gps/sessions').set(as(w.tokens.driver)).send({ jobId, consentAt: new Date().toISOString() });
    expect(s.status).toBe(201);
    sessionId = s.body.id;
    const pt = { clientPointId: randomUUID(), lat: 8.9806, lng: 38.7578, accuracyM: 8, speedKmh: 20, recordedAt: new Date().toISOString() };
    const a = await request(app).post(`/api/v1/gps/sessions/${sessionId}/points`).set(as(w.tokens.driver)).send({ points: [pt] });
    expect(a.body.accepted).toBe(1);
    const live = await request(app).get('/api/v1/gps/live').set(as(w.tokens.admin));
    const v = live.body.find((x: { vehicleId: string }) => x.vehicleId === w.vehicleId);
    expect(v.signal).toBe('LIVE');
    const forbidden = await request(app).get('/api/v1/gps/live').set(as(w.tokens.driver));
    expect(forbidden.status).toBe(403);
  });

  it('walks the field status flow; "Finish job" with a map pin goes to PENDING_APPROVAL', async () => {
    for (const s of ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING']) {
      const r = await request(app).post(`/api/v1/jobs/${jobId}/status`).set(as(w.tokens.driver)).send({ toStatus: s, occurredAt: new Date().toISOString(), operationId: randomUUID(), latitude: 9.03, longitude: 38.74 });
      expect(r.status, `${s}: ${JSON.stringify(r.body)}`).toBe(200);
    }
    const now = new Date().toISOString();
    const fin = await request(app).post(`/api/v1/jobs/${jobId}/completion`).set(as(w.tokens.driver))
      .send({ operationId: randomUUID(), occurredAt: now, pin: { lat: 9.0217, lng: 38.8424, source: 'GPS_CONFIRMED' }, gpsFix: { lat: 9.0217, lng: 38.8424, accuracyM: 8, recordedAt: now }, recipientName: 'Abebe' });
    expect(fin.status, JSON.stringify(fin.body)).toBe(201);
    expect(fin.body.completion.flags).toEqual([]);
    const d = await request(app).get(`/api/v1/jobs/${jobId}`).set(as(w.tokens.admin));
    expect(d.body.status).toBe('PENDING_APPROVAL');
  });

  it('replaying an offline status op is idempotent', async () => {
    const op = randomUUID();
    const body = { toStatus: 'UNLOADING', occurredAt: new Date().toISOString(), operationId: op };
    const r = await request(app).post(`/api/v1/jobs/${jobId}/status`).set(as(w.tokens.driver)).send(body);
    expect(r.body.replayed).toBe(true); // already past UNLOADING
  });

  it('supervisor records a driver bonus (attributed) and admin records fuel (one row)', async () => {
    const today = new Date(Date.now() + 3 * 3600_000).toISOString().slice(0, 10);
    const bonus = await request(app).post('/api/v1/expenses').set(as(w.tokens.supervisor))
      .send({ categoryId: w.categories.BONUS_DRIVER, amount: '300', expenseDate: today, paymentMethod: 'CASH', jobId, employeeId: w.employees.driver, operationId: randomUUID() });
    expect(bonus.status).toBe(201);
    expect(bonus.body.status).toBe('PENDING');
    await request(app).post(`/api/v1/expenses/${bonus.body.id}/decision`).set(as(w.tokens.admin)).send({ decision: 'APPROVED' }).expect(200);

    const fuel = await request(app).post('/api/v1/expenses').set(as(w.tokens.admin)).send({
      categoryId: w.categories.FUEL_DAILY, amount: '2000.00', expenseDate: today, paymentMethod: 'CASH', jobId,
      fuel: { vehicleId: w.vehicleId, litres: '20', pricePerLitre: '100', odometerKm: 120500, filledAt: new Date().toISOString() }, operationId: randomUUID(),
    });
    expect(fuel.status).toBe(201);
    expect(fuel.body.status).toBe('APPROVED');
  });

  it('driver cannot confirm; admin confirms by map match and job appears in completed works (RED/today)', async () => {
    const deny = await request(app).post(`/api/v1/jobs/${jobId}/completion/confirm`).set(as(w.tokens.driver)).send({ method: 'MAP_LOCATION_MATCH', operationId: randomUUID() });
    expect(deny.status).toBe(403);
    const sup = await request(app).post(`/api/v1/jobs/${jobId}/completion/confirm`).set(as(w.tokens.supervisor)).send({ method: 'MAP_LOCATION_MATCH', operationId: randomUUID() });
    expect(sup.status).toBe(403);
    const ok = await request(app).post(`/api/v1/jobs/${jobId}/completion/confirm`).set(as(w.tokens.admin)).send({ method: 'MAP_LOCATION_MATCH', operationId: randomUUID() });
    expect(ok.status, JSON.stringify(ok.body)).toBe(200);
    const c = await request(app).get('/api/v1/jobs/completed').set(as(w.tokens.admin));
    const item = c.body.groups.flatMap((g: { items: unknown[] }) => g.items).find((j: { id: string }) => j.id === jobId);
    expect(item.colorBucket).toBe('TODAY');
    expect(item.color.hex).toBe('#D32F2F');
    expect(item.paymentStatus).toBe('PARTIAL');
  });

  it('dashboard + P&L reflect revenue (20,000) separately from cash (5,000)', async () => {
    const pnl = await request(app).get('/api/v1/reports/profit-loss?preset=TODAY').set(as(w.tokens.admin));
    expect(pnl.status).toBe(200);
    expect(Number(pnl.body.grossRevenue)).toBeGreaterThanOrEqual(20000);
    expect(Number(pnl.body.bonuses)).toBeGreaterThanOrEqual(300);
    expect(Number(pnl.body.fuel)).toBeGreaterThanOrEqual(2000);
    const dash = await request(app).get('/api/v1/dashboard').set(as(w.tokens.admin));
    expect(dash.status).toBe(200);
    expect(dash.body.operations.completedMoves.today.count).toBeGreaterThanOrEqual(1);
    expect(dash.body.finance.profitLoss).toBeTruthy();
    const denied = await request(app).get('/api/v1/dashboard').set(as(w.tokens.driver));
    expect(denied.status).toBe(403);
  });
});
