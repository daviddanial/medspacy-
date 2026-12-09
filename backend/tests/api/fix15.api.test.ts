/** Fix 15 — the app fills the Address box from the pin: GET /geo/reverse (unchanged server endpoint, contract pinned here). */
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { randomUUID } from 'node:crypto';
import { createApp } from '../../src/app.js';
import { setGeocoder } from '../../src/modules/geo/geo.routes.js';
import type { Geocoder } from '../../src/modules/geo/geocoder.js';
import { seedTestWorld, type TestWorld } from './fixtures.js';

const app = createApp();
let w: TestWorld;
const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'Idempotency-Key': randomUUID() });
const asked: [number, number][] = [];
const fake: Geocoder = {
  search: async () => [],
  reverse: async (lat, lng) => { asked.push([lat, lng]); return lat > 9.5 ? null : { label: 'Edna Mall, Cameroon Street, Bole, Addis Ababa, 1000, Ethiopia', lat, lng, kind: 'mall' }; },
};
const reverse = (token: string, lat: number, lng: number) => request(app).get('/api/v1/geo/reverse').query({ lat, lng }).set(as(token));

beforeAll(async () => { w = await seedTestWorld(); setGeocoder(fake); });
afterAll(() => setGeocoder(null));

describe('Fix 15 — address from the pin', () => {
  it('returns the place name for the pin (office and drivers)', async () => {
    for (const t of [w.tokens.admin, w.tokens.driver]) {
      const r = await reverse(t, 8.99557, 38.78947);
      expect(r.status, JSON.stringify(r.body)).toBe(200);
      expect(r.body).toMatchObject({ label: expect.stringContaining('Edna Mall'), lat: 8.99557, lng: 38.78947 });
    }
  });
  it('no address known there → null (the app then writes the pin itself)', async () => {
    const r = await reverse(w.tokens.admin, 9.8, 38.7);
    expect(r.status).toBe(200);
    expect(r.body).toBeNull();
  });
  it('bad coordinates → 422; packers cannot use it', async () => {
    expect((await reverse(w.tokens.admin, 200, 38.7)).status).toBe(422);
    expect((await reverse(w.tokens.packer, 8.99, 38.78)).status).toBe(403);
  });
  it('not configured → 503 with a clear sentence (the app writes the pin instead)', async () => {
    setGeocoder(null);
    const r = await reverse(w.tokens.admin, 8.99, 38.78);
    expect(r.status).toBe(503);
    expect(r.body.error.code).toBe('GEOCODER_DISABLED');
    setGeocoder(fake);
  });
});
