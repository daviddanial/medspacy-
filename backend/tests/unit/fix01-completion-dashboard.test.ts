import { describe, expect, it, vi } from 'vitest';
import { BUCKET_OF, statusesIn } from '../../src/modules/jobs/job-buckets.js';
import { JOB_STATUSES } from '../../src/modules/jobs/job-state-machine.js';
import { evaluateEvidence, confirmationProblem } from '../../src/modules/completion/completion-evidence.js';
import { pinProblems, samePlaceWarning } from '../../src/lib/location-pin.js';
import { NominatimGeocoder } from '../../src/modules/geo/geocoder.js';

const DEST = { lat: 9.0107, lng: 38.7613, radiusM: 300 }; // Meskel Square area
const now = new Date('2026-11-20T09:00:00Z');

describe('job buckets (dashboard = list)', () => {
  it('every status belongs to exactly one bucket', () => {
    for (const s of JOB_STATUSES) expect(BUCKET_OF[s]).toBeTruthy();
    const all = ['SCHEDULED', 'IN_PROGRESS', 'AWAITING_CONFIRMATION', 'COMPLETED', 'CANCELLED'].flatMap((b) => statusesIn(b as never));
    expect(all.sort()).toEqual([...JOB_STATUSES].sort());
  });
  it('driver-finished jobs are visible as "awaiting confirmation", not lost', () => {
    expect(BUCKET_OF.PENDING_APPROVAL).toBe('AWAITING_CONFIRMATION');
    expect(statusesIn('IN_PROGRESS')).toEqual(['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING']);
  });
});

describe('completion evidence', () => {
  const fix = { lat: 9.0109, lng: 38.7615, accuracyM: 12, recordedAt: new Date('2026-11-20T08:59:30Z') };

  it('clean: GPS-confirmed pin at the destination -> map match allowed', () => {
    const e = evaluateEvidence({ pin: { lat: fix.lat, lng: fix.lng }, pinSource: 'GPS_CONFIRMED', gpsFix: fix, destination: DEST, submittedAt: now });
    expect(e.flags).toEqual([]);
    expect(e.distanceToDestinationM).toBeLessThan(50);
    expect(confirmationProblem(e, { method: 'MAP_LOCATION_MATCH', operationId: crypto.randomUUID() }, false)).toBeNull();
  });

  it('far from destination -> map match refused; phone call with number accepted', () => {
    const e = evaluateEvidence({ pin: { lat: 9.03, lng: 38.74 }, pinSource: 'GPS_CONFIRMED', gpsFix: { ...fix, lat: 9.03, lng: 38.74 }, destination: DEST, submittedAt: now });
    expect(e.flags).toEqual(['FAR_FROM_DESTINATION']);
    expect(e.distanceToDestinationM).toBeGreaterThan(2000);
    expect(confirmationProblem(e, { method: 'MAP_LOCATION_MATCH', operationId: crypto.randomUUID() }, false)).toMatch(/does not prove/);
    expect(confirmationProblem(e, { method: 'PHONE_CALL_CUSTOMER', operationId: crypto.randomUUID() }, false)).toMatch(/number you called/);
    expect(confirmationProblem(e, { method: 'PHONE_CALL_CUSTOMER', calledNumber: '+251911223344', operationId: crypto.randomUUID() }, false)).toBeNull();
    // Driver's own word with flags needs a written explanation
    expect(confirmationProblem(e, { method: 'PHONE_CALL_DRIVER', calledNumber: '+251911000001', operationId: crypto.randomUUID() }, false)).toMatch(/Explain/);
  });

  it('pin dragged away from GPS, weak/stale/mock fix and missing destination pin are flagged', () => {
    const e = evaluateEvidence({
      pin: { lat: DEST.lat, lng: DEST.lng }, pinSource: 'MANUAL_ADJUSTED',
      gpsFix: { lat: 9.02, lng: 38.75, accuracyM: 250, recordedAt: new Date('2026-11-20T08:40:00Z'), isMock: true },
      destination: null, submittedAt: now,
    });
    expect(e.flags.sort()).toEqual(['LOW_GPS_ACCURACY', 'MOCK_LOCATION', 'NO_DESTINATION_PIN', 'PIN_MOVED_FROM_GPS', 'STALE_GPS_FIX']);
    expect(evaluateEvidence({ pin: DEST, pinSource: 'MANUAL_ADJUSTED', gpsFix: null, destination: DEST, submittedAt: now }).flags).toEqual(['NO_GPS_FIX']);
  });

  it('photo evidence needs photos', () => {
    const e = evaluateEvidence({ pin: { lat: fix.lat, lng: fix.lng }, pinSource: 'GPS_CONFIRMED', gpsFix: fix, destination: DEST, submittedAt: now });
    expect(confirmationProblem(e, { method: 'PHOTO_EVIDENCE', operationId: crypto.randomUUID() }, false)).toMatch(/No photos/);
    expect(confirmationProblem(e, { method: 'PHOTO_EVIDENCE', operationId: crypto.randomUUID() }, true)).toBeNull();
  });
});

describe('location pins', () => {
  it('rejects 0,0 and pins outside Ethiopia; accepts Addis', () => {
    expect(pinProblems(0, 0)).toContain('PIN_AT_ZERO');
    expect(pinProblems(51.5, -0.12)).toEqual(['PIN_OUTSIDE_COUNTRY']);
    expect(pinProblems(9.0107, 38.7613)).toEqual([]);
    expect(samePlaceWarning({ latitude: 9.01, longitude: 38.76 }, { latitude: 9.0101, longitude: 38.7601 })).toBe(true);
  });
});

describe('geocoder proxy', () => {
  it('maps results, caches, and throttles to 1 request/second', async () => {
    const fetchFn = vi.fn(async () => ({ ok: true, status: 200, json: async () => [{ display_name: 'Edna Mall, Bole, Addis Ababa', lat: '8.9957', lon: '38.7896', type: 'mall' }] }));
    const sleep = vi.fn(async () => undefined);
    const g = new NominatimGeocoder({ baseUrl: 'https://geo.example', userAgent: 'test-agent', countryCodes: 'et' }, fetchFn, sleep);
    const r = await g.search('Edna Mall');
    expect(r).toEqual([{ label: 'Edna Mall, Bole, Addis Ababa', lat: 8.9957, lng: 38.7896, kind: 'mall' }]);
    await g.search('Edna Mall'); // cached
    expect(fetchFn).toHaveBeenCalledTimes(1);
    await g.search('Meskel Square');
    expect(sleep).toHaveBeenCalled(); // second distinct call within 1 s waits
    const [url, init] = fetchFn.mock.calls[0] as unknown as [string, { headers: Record<string, string> }];
    expect(url).toContain('countrycodes=et');
    expect(init.headers['User-Agent']).toBe('test-agent');
    expect(await g.search('ab')).toEqual([]);
  });
});
