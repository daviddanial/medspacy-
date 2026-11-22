import { describe, expect, it } from 'vitest';
import { completionBucket } from '../../src/lib/completion-color.js';
import { signalState, pickBestFix, isPlausibleJump } from '../../src/lib/geo.js';

describe('completion colour uses Addis-local completion day', () => {
  const now = new Date('2026-11-18T10:00:00Z'); // 13:00 Addis, Nov 18
  it('today = RED', () => expect(completionBucket(new Date('2026-11-17T21:30:00Z'), now)).toBe('TODAY')); // 00:30 Addis Nov 18
  it('yesterday = YELLOW', () => expect(completionBucket(new Date('2026-11-17T20:59:00Z'), now)).toBe('YESTERDAY')); // 23:59 Addis Nov 17
  it('older = GREEN', () => expect(completionBucket(new Date('2026-11-16T12:00:00Z'), now)).toBe('EARLIER'));
});

describe('GPS honesty', () => {
  const now = new Date('2026-11-18T10:00:00Z');
  it('live / stale / offline', () => {
    expect(signalState(new Date(now.getTime() - 30_000), now, 120, 900)).toBe('LIVE');
    expect(signalState(new Date(now.getTime() - 300_000), now, 120, 900)).toBe('STALE');
    expect(signalState(new Date(now.getTime() - 3600_000), now, 120, 900)).toBe('OFFLINE');
    expect(signalState(null, now, 120, 900)).toBe('OFFLINE');
    expect(signalState(new Date(now.getTime() - 10_000), now, 120, 900, 350)).toBe('NO_FIX');
  });
  it('freshest valid fix wins; device breaks ties', () => {
    const t = new Date('2026-11-18T09:59:00Z');
    expect(pickBestFix([{ source: 'PHONE' as const, recordedAt: t }, { source: 'DEVICE' as const, recordedAt: t }])?.source).toBe('DEVICE');
    expect(pickBestFix([{ source: 'PHONE' as const, recordedAt: new Date(t.getTime() + 1000) }, { source: 'DEVICE' as const, recordedAt: t }])?.source).toBe('PHONE');
  });
  it('rejects teleport jumps', () => {
    const a = { lat: 9.0, lng: 38.75, at: new Date('2026-11-18T09:00:00Z') };
    expect(isPlausibleJump(a, { lat: 9.6, lng: 38.75, at: new Date('2026-11-18T09:01:00Z') })).toBe(false); // ~66 km in 1 min
    expect(isPlausibleJump(a, { lat: 9.005, lng: 38.75, at: new Date('2026-11-18T09:01:00Z') })).toBe(true);
  });
});
