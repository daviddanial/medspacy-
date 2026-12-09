/** Fix 08 — report breakdown, past days closed automatically, map link resolve, live location links. */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { prisma } from '../../src/lib/prisma.js';
import { runAutoClose } from '../../src/modules/jobs/auto-close.service.js';
import { setResolveFetch } from '../../src/modules/geo/resolve.routes.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const Y = 2100 + Math.floor(Math.random() * 100), M = 1 + Math.floor(Math.random() * 12);
const d = (day: number) => `${Y}-${String(M).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
let admin = '';

beforeAll(async () => {
  w = await seedTestWorld();
  admin = (await prisma.user.findFirstOrThrow({ where: { role: { code: 'ADMIN' }, status: 'ACTIVE' } })).id;
});

describe('Fix 08 — breakdown by category and subcategory', () => {
  beforeAll(async () => {
    const exp = (code: string, amount: string, day: number, extra: object = {}) => prisma.expense.create({ data: {
      scope: code === 'HOUSE_RENT' ? 'MONTHLY' : 'DAILY', categoryId: w.categories[code]!, amount, expenseDate: new Date(d(day)), periodYear: Y, periodMonth: M,
      paymentMethod: 'CASH', status: 'APPROVED', recordedById: admin, approvedById: admin, jobId: w.jobs.driversJob, ...extra } });
    await exp('LABOR', '1500', 3, { employeeId: w.employees.packer });
    await exp('PACKERS', '500', 3, { employeeId: w.employees.packer });
    await exp('FUEL_DAILY', '800', 4, { vehicleId: w.vehicleId, jobId: null });
    await exp('HOUSE_RENT', '15000', 1, { jobId: null });
    const rec = await prisma.salaryRecord.create({ data: { employeeId: w.employees.driver, periodYear: Y, periodMonth: M, position: 'DRIVER', grossSalary: '7000', pensionEmployer: '770', netPayable: '6000', createdById: admin } });
    await prisma.salaryPayment.create({ data: { salaryRecordId: rec.id, amount: '6000', paidAt: new Date(`${d(28)}T09:00:00+03:00`), method: 'BANK_TRANSFER', paidById: admin } });
    const job = await prisma.movingJob.findUniqueOrThrow({ where: { id: w.jobs.driversJob } });
    for (const [type, amount, day] of [['ADVANCE', '5000', 2], ['FINAL', '15000', 6]] as const) {
      await prisma.payment.create({ data: { customerId: job.customerId, jobId: job.id, type, method: 'CASH', amount, receivedAt: new Date(`${d(day)}T10:00:00+03:00`), receivedById: admin } });
    }
  });
  const q = (kind: string) => ({ granularity: 'MONTH', calendar: 'GREGORIAN', date: d(15), kind });

  it('expenses: fixed categories with subcategories, salaries included, totals match the card above', async () => {
    const b = (await request(app).get('/api/v1/reports/breakdown').query(q('EXPENSE')).set(as(w.tokens.admin))).body;
    expect(b.total).toBe('23800.00');
    expect(b.categories.map((c: { code: string; slot: number; total: string }) => [c.code, c.slot, c.total])).toEqual([
      ['CREW', 0, '2000.00'], ['FUEL', 1, '800.00'], ['SALARIES', 4, '6000.00'], ['RENT_OFFICE', 5, '15000.00'],
    ]);
    expect(b.categories[0].subcategories.map((s: { code: string; total: string }) => [s.code, s.total])).toEqual([['LABOR', '1500.00'], ['PACKERS', '500.00']]);
    expect(b.categories[2].subcategories[0]).toMatchObject({ code: 'SALARY_DRIVER', label: 'Salary · Driver' });
    expect(b.bars).toHaveLength(12);
    const card = (await request(app).get('/api/v1/reports/period-summary').query(q('EXPENSE')).set(as(w.tokens.admin))).body;
    expect(card.total).toBe(b.total); // the card and the breakdown never disagree
  });
  it('income: service type → Advance / Full payment', async () => {
    const b = (await request(app).get('/api/v1/reports/breakdown').query(q('INCOME')).set(as(w.tokens.admin))).body;
    expect(b.categories[0]).toMatchObject({ code: 'LOCAL_MOVE', total: '20000.00' });
    expect(b.categories[0].subcategories.map((s: { label: string; total: string }) => [s.label, s.total])).toEqual([['Advance', '5000.00'], ['Full payment', '15000.00']]);
  });
  it('the dated entries behind a subcategory; field staff are refused', async () => {
    const e = (await request(app).get('/api/v1/reports/breakdown/entries').query({ ...q('EXPENSE'), category: 'CREW', subcategory: 'LABOR' }).set(as(w.tokens.admin))).body;
    expect(e).toHaveLength(1);
    expect(e[0]).toMatchObject({ date: d(3), amount: '1500.00', ownerType: 'EXPENSE' });
    const s = (await request(app).get('/api/v1/reports/breakdown/entries').query({ ...q('EXPENSE'), category: 'SALARIES', subcategory: 'SALARY_DRIVER' }).set(as(w.tokens.admin))).body;
    expect(s[0]).toMatchObject({ amount: '6000.00', ownerType: 'SALARY_PAYMENT' });
    expect((await request(app).get('/api/v1/reports/breakdown').query(q('EXPENSE')).set(as(w.tokens.driver))).status).toBe(403);
  });
});

describe('Fix 08 — past days are closed automatically', () => {
  const yesterday = { start: new Date(Date.now() - 36 * 3600_000), end: new Date(Date.now() - 30 * 3600_000) };
  const ids: Record<string, string> = {};
  beforeAll(async () => {
    const base = await prisma.movingJob.findUniqueOrThrow({ where: { id: w.jobs.driversJob } });
    const mk = async (status: string, tag: string) => {
      const j = await prisma.movingJob.create({ data: { number: `AC-${tag}-${randomUUID().slice(0, 6)}`, customerId: base.customerId, scheduledStart: yesterday.start, scheduledEnd: yesterday.end,
        pickupLocationId: base.pickupLocationId, destinationLocationId: base.destinationLocationId, agreedPrice: '9000', status: status as 'ASSIGNED', vehicleId: tag === 'started' ? w.vehicleId : null, createdById: admin } });
      ids[tag] = j.id;
      return j;
    };
    await mk('ASSIGNED', 'notstarted');
    await mk('LOADING', 'started');
    await prisma.jobStatusHistory.create({ data: { jobId: ids.started!, fromStatus: 'PACKING', toStatus: 'LOADING', changedById: admin, occurredAt: new Date(yesterday.start.getTime() + 3600_000), operationId: randomUUID() } });
    const pa = await mk('PENDING_APPROVAL', 'finished');
    await prisma.movingJob.update({ where: { id: pa.id }, data: { completedAt: new Date(yesterday.start.getTime() + 2 * 3600_000) } });
    await prisma.jobCompletion.create({ data: { jobId: pa.id, submittedById: admin, submittedAt: new Date(), pinLat: '8.99', pinLng: '38.75', pinSource: 'GPS_CONFIRMED', flags: [], photoKeys: [], operationId: randomUUID() } });
    const today = await prisma.movingJob.create({ data: { number: `AC-today-${randomUUID().slice(0, 6)}`, customerId: base.customerId, scheduledStart: new Date(), scheduledEnd: new Date(Date.now() + 3600_000),
      pickupLocationId: base.pickupLocationId, destinationLocationId: base.destinationLocationId, agreedPrice: '1', status: 'ASSIGNED', createdById: admin } });
    ids.today = today.id;
    const a = await request(app).post('/api/v1/appointments').set(as(w.tokens.admin)).send({ customerId: base.customerId, when: { scheduledStart: new Date(Date.now() + 86400_000).toISOString() }, durationHours: 3,
      pickup: { addressText: 'Summit', latitude: 9, longitude: 38.85, pinSource: 'MAP_PIN' }, destination: { addressText: 'Gerji', latitude: 8.99, longitude: 38.8, pinSource: 'MAP_PIN' }, estimatedPrice: '15000', acknowledgeWarnings: true });
    expect(a.status, JSON.stringify(a.body)).toBe(201);
    ids.appt = a.body.id;
    // time passes: the booked day is now yesterday
    await prisma.appointment.update({ where: { id: a.body.id }, data: { status: 'CONFIRMED', scheduledStart: yesterday.start, scheduledEnd: yesterday.end } });
  });

  it("applies the owner's rule and tells the office", async () => {
    const r = await runAutoClose();
    const job = (id: string) => prisma.movingJob.findUniqueOrThrow({ where: { id: ids[id]! } });
    expect(await job('notstarted')).toMatchObject({ status: 'CANCELLED', autoCloseKind: 'AUTO_CANCELLED_NOT_STARTED', autoCloseFromStatus: 'ASSIGNED' });
    const started = await job('started');
    expect(started).toMatchObject({ status: 'COMPLETED', autoCloseKind: 'AUTO_COMPLETED_DAY_PASSED' });
    expect(started.completedAt!.getTime()).toBeGreaterThanOrEqual(yesterday.end.getTime()); // revenue lands on the service day
    expect(started.completedAt!.getTime()).toBeLessThan(Date.now());
    expect(await job('finished')).toMatchObject({ status: 'COMPLETED', autoCloseKind: 'AUTO_CONFIRMED_DAY_PASSED' });
    expect((await prisma.jobCompletion.findFirstOrThrow({ where: { jobId: ids.finished } })).confirmationMethod).toBe('AUTO_DAY_PASSED');
    expect((await job('today')).status).toBe('ASSIGNED'); // today is not over
    expect(await prisma.appointment.findUniqueOrThrow({ where: { id: ids.appt } })).toMatchObject({ status: 'CANCELLED', autoCloseKind: 'AUTO_CANCELLED_NOT_STARTED' });
    expect(r.cancelledJobs.length + r.completedJobs.length + r.confirmedJobs.length + r.cancelledAppointments.length).toBeGreaterThanOrEqual(4);
    expect(await prisma.notification.count({ where: { userId: admin, type: 'AUTO_CLOSED' } })).toBeGreaterThan(0);
    const hist = await prisma.jobStatusHistory.findFirstOrThrow({ where: { jobId: ids.started, toStatus: 'COMPLETED' }, include: { } });
    expect(hist.note).toMatch(/automatically/);
  });
  it('running again changes nothing; the review list shows them; an auto-cancelled booking can get a new date', async () => {
    const again = await runAutoClose();
    expect([...again.cancelledJobs, ...again.completedJobs, ...again.confirmedJobs, ...again.cancelledAppointments].some((n) => n.startsWith('AC-'))).toBe(false);
    const recent = (await request(app).get('/api/v1/auto-close/recent').set(as(w.tokens.admin))).body;
    expect(recent.some((x: { id: string }) => x.id === ids.started)).toBe(true);
    const r = await request(app).post(`/api/v1/appointments/${ids.appt}/reschedule`).set(as(w.tokens.admin))
      .send({ when: { scheduledStart: new Date(Date.now() + 5 * 86400_000).toISOString() }, reason: 'customer still wants to move' });
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body).toMatchObject({ status: 'RESCHEDULED', autoCloseKind: null });
  });
});

describe('Fix 08 — paste a map link', () => {
  const resolve = (text: string) => request(app).get('/api/v1/geo/resolve').query({ text }).set(as(w.tokens.admin));
  it('Telegram / Google link and plus code are read directly', async () => {
    expect((await resolve('https://maps.google.com/maps?q=8.995082,38.753948')).body).toMatchObject({ lat: 8.995082, lng: 38.753948, source: 'GOOGLE', outsideEthiopia: false });
    expect((await resolve('47.3655625, 8.5249375')).body.outsideEthiopia).toBe(true);
  });
  it('a short link is followed (map hosts only) and the pin is read from where it lands', async () => {
    const seen: string[] = [];
    setResolveFetch(async (url) => {
      seen.push(url);
      return { status: 302, headers: { get: (n: string) => (n === 'location' ? 'https://www.google.com/maps/place/Edna+Mall/@8.99,38.78,17z/data=!3d8.99552!4d38.78947' : null) } };
    });
    const r = await resolve('Look: https://maps.app.goo.gl/AbCdEf123');
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body).toMatchObject({ lat: 8.99552, lng: 38.78947 });
    expect(seen).toEqual(['https://maps.app.goo.gl/AbCdEf123']);
    seen.length = 0;
    expect((await resolve('https://intranet.local/secret')).status).toBe(422);
    expect(seen).toEqual([]); // never fetched
  });
});

describe('Fix 08 — live location link (like Telegram)', () => {
  let share: { id: string; token: string; url: string };
  beforeAll(async () => {
    await prisma.$executeRaw`SELECT ensure_gps_partition(date_trunc('month', now())::date)`;
    await prisma.gpsLocation.create({ data: { source: 'PHONE', vehicleId: w.vehicleId, latitude: '8.995082', longitude: '38.753948', speedKmh: '32', recordedAt: new Date() } });
  });
  it('office shares a truck; anyone with the link sees it move — no customer data', async () => {
    const r = await request(app).post('/api/v1/gps/live-shares').set(as(w.tokens.admin)).send({ vehicleId: w.vehicleId, minutes: 60 });
    expect(r.status, JSON.stringify(r.body)).toBe(201);
    share = r.body;
    expect(share.url).toMatch(/\/t\/[A-Za-z0-9_-]{43}$/);
    const v = await request(app).get(`/api/v1/public/live/${share.token}`);
    expect(v.status).toBe(200);
    expect(v.body.position).toMatchObject({ lat: 8.995082, lng: 38.753948, speedKmh: 32 });
    expect(JSON.stringify(v.body)).not.toMatch(/customer|phone|Test Customer/i);
    const page = await request(app).get(`/t/${share.token}`);
    expect(page.status).toBe(200);
    expect(page.headers['content-security-policy']).toMatch(/script-src 'self' 'nonce-[^']+'; /); // own server + one inline script
    expect(page.text).toContain('Live location');
    expect(page.text).toContain('/static/leaflet/leaflet.js'); // no CDN: served by this server
    expect(page.text).toContain('class="truck"'); // animated truck marker
    expect(page.text).toContain('prefers-reduced-motion'); // still truck when the phone asks for less motion
    const lib = await request(app).get('/static/leaflet/leaflet.js');
    expect(lib.status).toBe(200);
  });
  it('stop sharing → the link says it ended; bad tokens and drivers without a job are refused', async () => {
    expect((await request(app).post(`/api/v1/gps/live-shares/${share.id}/revoke`).set(as(w.tokens.admin))).status).toBe(204);
    const v = await request(app).get(`/api/v1/public/live/${share.token}`);
    expect([v.status, v.body.ended]).toEqual([410, true]);
    expect((await request(app).get(`/api/v1/public/live/${'x'.repeat(43)}`)).status).toBe(404);
    expect((await request(app).post('/api/v1/gps/live-shares').set(as(w.tokens.driver)).send({ vehicleId: w.vehicleId })).status).toBe(403);
  });
  it('a driver shares their own job "until the job ends"', async () => {
    await prisma.movingJob.update({ where: { id: w.jobs.driversJob }, data: { vehicleId: w.vehicleId, status: 'IN_TRANSIT' } });
    const r = await request(app).post('/api/v1/gps/live-shares').set(as(w.tokens.driver)).send({ jobId: w.jobs.driversJob, untilJobEnds: true });
    expect(r.status, JSON.stringify(r.body)).toBe(201);
    expect((await request(app).get(`/api/v1/public/live/${r.body.token}`)).body.job.number).toMatch(/^TJ-/);
    await prisma.movingJob.update({ where: { id: w.jobs.driversJob }, data: { status: 'COMPLETED', completedAt: new Date() } });
    expect((await request(app).get(`/api/v1/public/live/${r.body.token}`)).status).toBe(410);
  });
});
