import { describe, expect, it } from 'vitest';
import { computeHeat, dayLevel, partsForWindow, ethiopianMonthDays, gregorianMonthDays, slotRange, dateSpan, ymd } from '../../src/modules/availability/day-slots.js';

describe('half-day slots', () => {
  it('morning / afternoon / full day map to Addis wall-clock in UTC', () => {
    const d = { year: 2026, month: 11, day: 22 };
    expect(slotRange(d, ['MORNING'])).toEqual({ start: new Date('2026-11-22T04:00:00Z'), end: new Date('2026-11-22T09:30:00Z') });
    expect(slotRange(d, ['AFTERNOON'])).toEqual({ start: new Date('2026-11-22T10:00:00Z'), end: new Date('2026-11-22T15:30:00Z') });
    expect(slotRange(d, ['AFTERNOON', 'MORNING'])).toEqual({ start: new Date('2026-11-22T04:00:00Z'), end: new Date('2026-11-22T15:30:00Z') });
  });

  it('day level: free / partial / full / no capacity', () => {
    expect(dayLevel(6, 0)).toBe('FREE');
    expect(dayLevel(6, 1)).toBe('PARTIAL');
    expect(dayLevel(6, 6)).toBe('FULL');
    expect(dayLevel(0, 0)).toBe('NO_CAPACITY');
  });

  it('heat map: 3 trucks, bookings, a maintenance block', () => {
    const days = [{ year: 2026, month: 11, day: 23 }, { year: 2026, month: 11, day: 24 }, { year: 2026, month: 11, day: 25 }];
    const vehicles = [{ id: 'A' }, { id: 'B' }, { id: 'C' }];
    const blocks = [{ vehicleId: 'C', fromDate: '2026-11-24', toDate: '2026-11-25' }];
    const bookings = [
      { vehicleId: 'A', date: '2026-11-23', part: 'MORNING' as const },
      { vehicleId: 'A', date: '2026-11-24', part: 'MORNING' as const }, { vehicleId: 'A', date: '2026-11-24', part: 'AFTERNOON' as const },
      { vehicleId: 'B', date: '2026-11-24', part: 'MORNING' as const }, { vehicleId: 'B', date: '2026-11-24', part: 'AFTERNOON' as const },
    ];
    const [d23, d24, d25] = computeHeat(days, vehicles, blocks, bookings);
    expect(d23).toMatchObject({ level: 'PARTIAL', free: { MORNING: 2, AFTERNOON: 3 }, capacity: { MORNING: 3, AFTERNOON: 3 } });
    expect(d24).toMatchObject({ level: 'FULL', capacity: { MORNING: 2, AFTERNOON: 2 }, free: { MORNING: 0, AFTERNOON: 0 }, ratio: 1 }); // C in garage
    expect(d25).toMatchObject({ level: 'FREE', capacity: { MORNING: 2, AFTERNOON: 2 } });
    expect(computeHeat(days, [], [], [])[0]!.level).toBe('NO_CAPACITY');
  });

  it('afternoon-only maintenance keeps the morning bookable', () => {
    const [d] = computeHeat([{ year: 2026, month: 11, day: 23 }], [{ id: 'A' }], [{ vehicleId: 'A', fromDate: '2026-11-23', toDate: '2026-11-23', part: 'AFTERNOON' }], []);
    expect(d).toMatchObject({ capacity: { MORNING: 1, AFTERNOON: 0 }, level: 'FREE' });
  });

  it('Ethiopian months: Hidar 2019 = 30 days from 2026-11-10; Pagume 2019 has 6 days (leap year)', () => {
    const hidar = ethiopianMonthDays(2019, 3);
    expect(hidar).toHaveLength(30);
    expect(ymd(hidar[0]!)).toBe('2026-11-10');
    expect(ymd(hidar[12]!)).toBe('2026-11-22'); // Hidar 13, 2019 — the date on the owner's dashboard
    expect(ethiopianMonthDays(2019, 13)).toHaveLength(6);
    expect(ethiopianMonthDays(2018, 13)).toHaveLength(5);
    expect(gregorianMonthDays(2028, 2)).toHaveLength(29);
  });

  it('multi-day span', () => {
    expect(dateSpan({ year: 2026, month: 11, day: 30 }, { year: 2026, month: 12, day: 2 }).map(ymd)).toEqual(['2026-11-30', '2026-12-01', '2026-12-02']);
    expect(() => dateSpan({ year: 2026, month: 12, day: 2 }, { year: 2026, month: 11, day: 30 })).toThrow();
  });

  it('backfill rule for old bookings', () => {
    const t = (h: string) => new Date(`2026-11-22T${h}:00+03:00`);
    expect(partsForWindow(t('08:00'), t('12:00'))).toEqual(['MORNING']);
    expect(partsForWindow(t('13:00'), t('17:00'))).toEqual(['AFTERNOON']);
    expect(partsForWindow(t('09:00'), t('15:00'))).toEqual(['MORNING', 'AFTERNOON']);
    expect(partsForWindow(t('08:00'), new Date('2026-11-23T10:00:00+03:00'))).toEqual(['MORNING', 'AFTERNOON']);
  });
});
