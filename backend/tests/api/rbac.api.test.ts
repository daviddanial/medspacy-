/**
 * Integration tests — require a disposable PostgreSQL (docker compose -f infra/docker-compose.test.yml up -d)
 * and DATABASE_URL pointing at it. Run: npm run test:api
 */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { createApp } from '../../src/app.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

let w: TestWorld;
const app = createApp();
beforeAll(async () => { w = await seedTestWorld(); });

describe('RBAC is enforced server-side', () => {
  it('driver cannot read financial reports', async () => {
    const r = await request(app).get('/api/v1/reports/profit-loss').set('Authorization', `Bearer ${w.tokens.driver}`);
    expect(r.status).toBe(403);
  });
  it('driver cannot see a job they are not assigned to (404, not 403)', async () => {
    const r = await request(app).get(`/api/v1/jobs/${w.jobs.otherDriversJob}`).set('Authorization', `Bearer ${w.tokens.driver}`);
    expect(r.status).toBe(404);
  });
  it('driver job payload never contains price fields', async () => {
    const r = await request(app).get(`/api/v1/jobs/${w.jobs.driversJob}`).set('Authorization', `Bearer ${w.tokens.driver}`);
    expect(r.status).toBe(200);
    expect(r.body).not.toHaveProperty('agreedPrice');
    expect(r.body).not.toHaveProperty('outstanding');
  });
  it('driver cannot post GPS into another driver session', async () => {
    const r = await request(app).post(`/api/v1/gps/sessions/${w.sessions.otherDriver}/points`).set('Authorization', `Bearer ${w.tokens.driver}`)
      .send({ points: [{ clientPointId: crypto.randomUUID(), lat: 9, lng: 38.7, recordedAt: new Date().toISOString() }] });
    expect(r.status).toBe(404);
  });
  it('supervisor cannot record MONTHLY expenses', async () => {
    const r = await request(app).post('/api/v1/expenses').set('Authorization', `Bearer ${w.tokens.supervisor}`).set('Idempotency-Key', crypto.randomUUID())
      .send({ categoryId: w.categories.HOUSE_RENT, amount: '1000', expenseDate: '2026-11-18', paymentMethod: 'CASH', operationId: crypto.randomUUID() });
    expect(r.status).toBe(403);
  });
  it('same Idempotency-Key replays instead of duplicating a payment', async () => {
    const key = crypto.randomUUID();
    const body = { jobId: w.jobs.driversJob, type: 'PARTIAL', method: 'CASH', amount: '100', receivedAt: new Date().toISOString(), operationId: key };
    const a = await request(app).post('/api/v1/payments').set('Authorization', `Bearer ${w.tokens.admin}`).set('Idempotency-Key', key).send(body);
    const b = await request(app).post('/api/v1/payments').set('Authorization', `Bearer ${w.tokens.admin}`).set('Idempotency-Key', key).send(body);
    expect(b.headers['idempotent-replayed']).toBe('true');
    expect(b.body.payment.id).toBe(a.body.payment.id);
  });
});
