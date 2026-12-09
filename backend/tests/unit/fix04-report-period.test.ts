import { describe, expect, it } from 'vitest';
import { lastPeriods, periodContaining, periodInstants, shiftPeriod, ymd } from '../../src/modules/reports/report-period.js';

const d = (s: string) => { const [year, month, day] = s.split('-').map(Number) as [number, number, number]; return { year, month, day }; };

describe('report periods', () => {
  it('DAY: Hidar 13, 2019 = 2026-11-22, Addis midnight boundaries', () => {
    const p = periodContaining(d('2026-11-22'), 'DAY', 'ETHIOPIAN');
    expect(p.label.en).toBe('Hidar 13, 2019 (2026-11-22)');
    expect(periodInstants(p)).toEqual({ start: new Date('2026-11-21T21:00:00Z'), end: new Date('2026-11-22T21:00:00Z') });
  });

  it('WEEK: Monday to Sunday, across month and year ends', () => {
    const w = periodContaining(d('2026-11-22'), 'WEEK', 'GREGORIAN'); // Sunday
    expect([ymd(w.start), ymd(w.endExclusive)]).toEqual(['2026-11-16', '2026-11-23']);
    expect(w.label.en).toBe('Nov 16 – Nov 22, 2026');
    const ny = periodContaining(d('2027-01-01'), 'WEEK', 'GREGORIAN'); // Friday
    expect([ymd(ny.start), ymd(ny.endExclusive)]).toEqual(['2026-12-28', '2027-01-04']);
    expect(periodContaining(d('2026-11-22'), 'WEEK', 'ETHIOPIAN').label.en).toBe('Hidar 7 – Hidar 13, 2019');
  });

  it('MONTH: Ethiopian Hidar 2019 (30 days) and Gregorian November', () => {
    const et = periodContaining(d('2026-11-22'), 'MONTH', 'ETHIOPIAN');
    expect([ymd(et.start), ymd(et.endExclusive), et.label.en, et.label.am]).toEqual(['2026-11-10', '2026-12-10', 'Hidar 2019', 'ኅዳር 2019']);
    const g = periodContaining(d('2026-11-22'), 'MONTH', 'GREGORIAN');
    expect([ymd(g.start), ymd(g.endExclusive), g.label.en]).toEqual(['2026-11-01', '2026-12-01', 'November 2026']);
  });

  it('MONTH: Pagume is its own short month; next month is Meskerem of the next year', () => {
    const pg = periodContaining(d('2027-09-08'), 'MONTH', 'ETHIOPIAN'); // Pagume 2019 (leap: 6 days)
    expect(pg.label.en).toBe('Pagume 2019');
    expect([ymd(pg.start), ymd(pg.endExclusive)]).toEqual(['2027-09-06', '2027-09-12']);
    expect(shiftPeriod(pg, 1).label.en).toBe('Meskerem 2020');
  });

  it('YEAR: Ethiopian year starts at Enkutatash', () => {
    const y = periodContaining(d('2026-11-22'), 'YEAR', 'ETHIOPIAN');
    expect([ymd(y.start), ymd(y.endExclusive), y.label.en]).toEqual(['2026-09-11', '2027-09-12', '2019 E.C.']);
  });

  it('navigation and chart bars', () => {
    const day = periodContaining(d('2026-03-01'), 'DAY', 'GREGORIAN');
    expect(ymd(shiftPeriod(day, -1).start)).toBe('2026-02-28');
    expect(ymd(shiftPeriod(periodContaining(d('2028-03-01'), 'DAY', 'GREGORIAN'), -1).start)).toBe('2028-02-29'); // leap day
    const bars = lastPeriods(periodContaining(d('2026-11-22'), 'MONTH', 'GREGORIAN'), 12);
    expect(bars.map((b) => b.short.en)).toEqual(['Dec', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov']);
    expect(lastPeriods(periodContaining(d('2026-11-22'), 'WEEK', 'GREGORIAN'), 12)[0]!.key).toBe('W2026-08-31'); // 12 weeks: Aug 31 … Nov 16
    expect(lastPeriods(periodContaining(d('2026-11-22'), 'DAY', 'ETHIOPIAN'), 14).map((b) => b.short.en).slice(-3)).toEqual(['11', '12', '13']);
  });
});
