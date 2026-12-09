/** Fix 10 — road route for the driver's map (truck → stop 1 → stop 2). */
import { beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { haversineM, setRouteFetch, straightRoute } from '../../src/modules/geo/route.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
beforeAll(async () => { w = await seedTestWorld(); });

describe('Fix 10 — route', () => {
  it('distance maths', () => {
    expect(haversineM({ lat: 9, lng: 38.75 }, { lat: 9.01, lng: 38.75 })).toBeCloseTo(1112, -1);
    const s = straightRoute([{ lat: 9, lng: 38.75 }, { lat: 9.01, lng: 38.75 }]);
    expect(s).toMatchObject({ source: 'STRAIGHT', distanceM: 1446 });
    expect(s.durationS).toBe(208);
  });
  it('a driver gets the road route from OSRM (lng,lat order handled)', async () => {
    const asked: string[] = [];
    setRouteFetch(async (url) => {
      asked.push(url);
      return { ok: true, json: async () => ({ code: 'Ok', routes: [{ distance: 5230.4, duration: 611.2, geometry: { coordinates: [[38.75, 9.0], [38.76, 9.005], [38.7895, 8.9955]] } }] }) };
    });
    const r = await request(app).get('/api/v1/geo/route').query({ points: '9.0,38.75;8.9955,38.7895' }).set(as(w.tokens.driver));
    expect(r.status, JSON.stringify(r.body)).toBe(200);
    expect(r.body).toMatchObject({ source: 'OSRM', distanceM: 5230, durationS: 611 });
    expect(r.body.polyline[2]).toEqual([8.9955, 38.7895]);
    expect(asked[0]).toContain('/route/v1/driving/38.750000,9.000000;38.789500,8.995500');
  });
  it('router down → straight line with an estimate (never an error on the map)', async () => {
    setRouteFetch(async () => { throw new Error('offline'); });
    const r = await request(app).get('/api/v1/geo/route').query({ points: '9.1,38.70;9.11,38.70;9.12,38.71' }).set(as(w.tokens.driver));
    expect(r.body.source).toBe('STRAIGHT');
    expect(r.body.polyline).toHaveLength(3);
  });
  it('bad input → 422; packers (no completion right) → 403', async () => {
    expect((await request(app).get('/api/v1/geo/route').query({ points: '9,38' }).set(as(w.tokens.driver))).status).toBe(422);
    expect((await request(app).get('/api/v1/geo/route').query({ points: '9.0,38.75;9.1,38.8' }).set(as(w.tokens.packer))).status).toBe(403);
  });
});
