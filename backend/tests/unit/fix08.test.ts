import { describe, expect, it } from 'vitest';
import { autoCloseAction, closesAt } from '../../src/modules/jobs/auto-close.service.js';
import { ADDIS, decodePlusCode, encodePlusPrefix, parseMapInput, recoverPlusCode } from '../../src/modules/geo/map-link.js';
import { buildBreakdown, expenseGroupOf } from '../../src/modules/reports/breakdown.service.js';
import { periodContaining, lastPeriods } from '../../src/modules/reports/report-period.js';
import { shareExpiry } from '../../src/modules/live-share/live-share.service.js';

describe('Fix 08 — past days close automatically', () => {
  const end = new Date('2026-11-21T15:30:00Z'); // 18:30 in Addis on Hidar 12 (21 Nov)
  it('the day counts as passed at Addis midnight (+ grace)', () => {
    expect(closesAt(end).toISOString()).toBe('2026-11-21T21:00:00.000Z');
    expect(closesAt(end, 6).toISOString()).toBe('2026-11-22T03:00:00.000Z');
    expect(closesAt(new Date('2026-11-21T21:00:00Z')).toISOString()).toBe('2026-11-21T21:00:00.000Z'); // ends exactly at midnight → that day
  });
  it("owner's rule: not started → cancel; started → complete; finished but not confirmed → confirm", () => {
    const at = (iso: string) => new Date(iso);
    expect(autoCloseAction({ kind: 'JOB', status: 'ASSIGNED', scheduledEnd: end }, at('2026-11-21T20:59:00Z'))).toBeNull();
    expect(autoCloseAction({ kind: 'JOB', status: 'ASSIGNED', scheduledEnd: end }, at('2026-11-21T21:00:00Z'))).toBe('CANCEL');
    expect(autoCloseAction({ kind: 'JOB', status: 'LOADING', scheduledEnd: end }, at('2026-11-22T06:00:00Z'))).toBe('COMPLETE');
    expect(autoCloseAction({ kind: 'JOB', status: 'PENDING_APPROVAL', scheduledEnd: end }, at('2026-11-22T06:00:00Z'))).toBe('CONFIRM');
    expect(autoCloseAction({ kind: 'JOB', status: 'COMPLETED', scheduledEnd: end }, at('2026-11-22T06:00:00Z'))).toBeNull();
    expect(autoCloseAction({ kind: 'APPOINTMENT', status: 'CONFIRMED', scheduledEnd: end }, at('2026-11-22T06:00:00Z'))).toBe('CANCEL');
    expect(autoCloseAction({ kind: 'APPOINTMENT', status: 'CONVERTED_TO_JOB', scheduledEnd: end }, at('2026-11-22T06:00:00Z'))).toBeNull();
  });
});

describe('Fix 08 — paste a map link, coordinates or plus code', () => {
  const near = (p: { lat: number; lng: number } | null, lat: number, lng: number) => { expect(p).not.toBeNull(); expect(p!.lat).toBeCloseTo(lat, 4); expect(p!.lng).toBeCloseTo(lng, 4); };
  it('plain, DMS and geo:', () => {
    near(parseMapInput('8.995082, 38.753948'), 8.995082, 38.753948);
    near(parseMapInput('8.995082 38.753948'), 8.995082, 38.753948);
    near(parseMapInput(`8°59'42.3"N 38°45'14.2"E`), 8.995083, 38.753944);
    near(parseMapInput('geo:8.995,38.754?q=8.995,38.754(Home)'), 8.995, 38.754);
    expect(parseMapInput('call me at 0911223344')).toBeNull();
  });
  it('Google, Telegram, Apple, OSM, Waze links', () => {
    expect(parseMapInput('https://maps.google.com/maps?q=8.995082,38.753948&ll=8.995082,38.753948&z=16')).toMatchObject({ lat: 8.995082, source: 'GOOGLE' }); // Telegram
    near(parseMapInput('https://www.google.com/maps/place/Edna+Mall/@8.9963,38.7889,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d8.99552!4d38.78947'), 8.99552, 38.78947); // pin, not viewport
    near(parseMapInput('https://www.google.com/maps/search/8.995082,+38.753948'), 8.995082, 38.753948);
    near(parseMapInput('https://www.google.com/maps/@8.9963,38.7889,15z'), 8.9963, 38.7889);
    expect(parseMapInput('https://maps.apple.com/?ll=8.9950,38.7539&q=Dropped%20Pin')).toMatchObject({ lat: 8.995, source: 'APPLE' });
    near(parseMapInput('https://www.openstreetmap.org/?mlat=8.9950&mlon=38.7539#map=17/8.99/38.75'), 8.995, 38.7539);
    near(parseMapInput('https://www.openstreetmap.org/#map=17/8.99500/38.75390'), 8.995, 38.7539);
    near(parseMapInput('https://waze.com/ul?ll=8.995,38.7539&navigate=yes'), 8.995, 38.7539);
    expect(parseMapInput('https://maps.app.goo.gl/AbCdEf123')).toBeNull(); // needs following
  });
  it('plus codes: full, and short ones recovered near Addis', () => {
    near(decodePlusCode('8FVC9G8F+6X'), 47.3655625, 8.5249375);
    near(recoverPlusCode('9G8F+6X', { lat: 47.4, lng: 8.6 }), 47.3655625, 8.5249375);
    const code10 = encodePlusPrefix(9.0192, 38.7525, 10);
    const full = `${code10.slice(0, 8)}+${code10.slice(8)}`;
    const p = decodePlusCode(full)!;
    expect(Math.abs(p.lat - 9.0192)).toBeLessThan(0.0002);
    const short = full.slice(4); // e.g. "2QXX+XX" — what Google shows with "Addis Ababa"
    near(parseMapInput(`${short} Addis Ababa`), p.lat, p.lng);
    near(recoverPlusCode(short, ADDIS), p.lat, p.lng);
  });
});

describe('Fix 08 — breakdown and live share rules', () => {
  it('expense codes map to fixed categories', () => {
    expect(['LABOR', 'BONUS_DRIVER', 'FUEL_DAILY', 'STAIRS', 'ENGINE_OIL', 'HOUSE_RENT', 'SALARY_DRIVER', 'NEW_THING'].map(expenseGroupOf))
      .toEqual(['CREW', 'CREW', 'FUEL', 'JOB_EXTRAS', 'VEHICLE', 'RENT_OFFICE', 'SALARIES', 'OTHER']);
  });
  it('categories keep their colour slot; subcategories, shares and per-bar values add up', () => {
    const period = periodContaining({ year: 2031, month: 3, day: 10 }, 'MONTH', 'GREGORIAN');
    const bars = lastPeriods(period, 3);
    const r = (day: string, sub: string, total: string, order = 1) => ({ day, group: expenseGroupOf(sub), sub, subLabel: sub, order, total, n: 1 });
    const b = buildBreakdown([r('2031-03-02', 'FUEL_DAILY', '800', 15), r('2031-03-05', 'LABOR', '1500', 1), r('2031-03-05', 'PACKERS', '500', 2), r('2031-02-10', 'LABOR', '300', 1)], period, bars, 'EXPENSE');
    expect(b.total).toBe('2800.00');
    expect(b.categories.map((c) => [c.code, c.slot, c.total, c.share])).toEqual([['CREW', 0, '2000.00', 71.4], ['FUEL', 1, '800.00', 28.6]]);
    expect(b.categories[0]!.subcategories.map((s) => [s.code, s.slot, s.total, s.series])).toEqual([['LABOR', 0, '1500.00', ['0.00', '300.00', '1500.00']], ['PACKERS', 1, '500.00', ['0.00', '0.00', '500.00']]]);
  });
  it('a live share lasts 15 min – 24 h; "until the job ends" follows the job', () => {
    const now = new Date('2026-11-22T06:00:00Z');
    expect(shareExpiry(now, { minutes: 5 }).toISOString()).toBe('2026-11-22T06:15:00.000Z');
    expect(shareExpiry(now, { minutes: 60 * 48 }).toISOString()).toBe('2026-11-23T06:00:00.000Z');
    expect(shareExpiry(now, { untilJobEnds: true, jobScheduledEnd: new Date('2026-11-22T12:00:00Z') }).toISOString()).toBe('2026-11-22T18:00:00.000Z');
  });
});
