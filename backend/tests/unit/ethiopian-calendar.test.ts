import { describe, expect, it } from 'vitest';
import {
  toEthiopian, toGregorian, isEthiopianLeapYear, daysInEthiopianMonth, instantFromEthiopian,
  addisLocalDate, ethiopianFiscalYearRange, ethiopianClock,
} from '../../src/lib/ethiopian-calendar.js';

// Shared vectors — the Flutter test suite uses the SAME table.
const VECTORS: [string, [number, number, number]][] = [
  ['2023-09-11', [2015, 13, 6]], // Pagume 6 (leap year 2015)
  ['2023-09-12', [2016, 1, 1]], // Enkutatash after a leap year
  ['2024-01-07', [2016, 4, 28]], // Genna
  ['2024-02-29', [2016, 6, 21]], // Gregorian leap day
  ['2024-09-10', [2016, 13, 5]], // last day of non-leap 2016
  ['2024-09-11', [2017, 1, 1]],
  ['2025-09-11', [2018, 1, 1]],
  ['2019-09-12', [2012, 1, 1]],
  ['2000-01-01', [1992, 4, 22]],
];

describe('Ethiopian calendar', () => {
  it.each(VECTORS)('%s <-> %j', (g, [y, m, d]) => {
    const [gy, gm, gd] = g.split('-').map(Number) as [number, number, number];
    expect(toEthiopian({ year: gy, month: gm, day: gd })).toEqual({ year: y, month: m, day: d });
    expect(toGregorian({ year: y, month: m, day: d })).toEqual({ year: gy, month: gm, day: gd });
  });

  it('round-trips every day 1990–2040', () => {
    for (let t = Date.UTC(1990, 0, 1); t < Date.UTC(2040, 0, 1); t += 86400_000) {
      const dt = new Date(t);
      const g = { year: dt.getUTCFullYear(), month: dt.getUTCMonth() + 1, day: dt.getUTCDate() };
      expect(toGregorian(toEthiopian(g))).toEqual(g);
    }
  });

  it('leap years and Pagume length', () => {
    expect(isEthiopianLeapYear(2015)).toBe(true);
    expect(isEthiopianLeapYear(2016)).toBe(false);
    expect(daysInEthiopianMonth(2015, 13)).toBe(6);
    expect(daysInEthiopianMonth(2016, 13)).toBe(5);
    expect(() => toGregorian({ year: 2016, month: 13, day: 6 })).toThrow();
  });

  it('builds a canonical UTC instant from Ethiopian date + Addis time', () => {
    // Meskerem 1, 2017 at 01:30 Addis = 2024-09-10T22:30Z (crosses UTC midnight)
    const i = instantFromEthiopian({ year: 2017, month: 1, day: 1 }, 1, 30);
    expect(i.toISOString()).toBe('2024-09-10T22:30:00.000Z');
    expect(addisLocalDate(i)).toEqual({ year: 2024, month: 9, day: 11 });
  });

  it('fiscal year EFY 2017 = 2024-07-08 .. 2025-07-07', () => {
    expect(ethiopianFiscalYearRange(2017)).toEqual({ start: { year: 2024, month: 7, day: 8 }, endInclusive: { year: 2025, month: 7, day: 7 } });
  });

  it('Ethiopian clock', () => {
    expect(ethiopianClock(7, 0)).toMatchObject({ hour: 1, period: 'morning' });
    expect(ethiopianClock(8, 30)).toMatchObject({ hour: 2, minute: 30 });
    expect(ethiopianClock(0, 15)).toMatchObject({ hour: 6, period: 'night' });
  });
});
