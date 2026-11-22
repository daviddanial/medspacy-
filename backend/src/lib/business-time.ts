import { addisLocalDate, toEthiopian, formatEthiopian, ethiopianClock, type GregorianDate } from './ethiopian-calendar.js';

const OFFSET_MS = 3 * 60 * 60 * 1000; // Africa/Addis_Ababa, UTC+3, no DST

/** [start, end) UTC instants covering an Addis local calendar day. */
export function addisDayRange(d: GregorianDate): { start: Date; end: Date } {
  const start = new Date(Date.UTC(d.year, d.month - 1, d.day) - OFFSET_MS);
  return { start, end: new Date(start.getTime() + 24 * 3600 * 1000) };
}

export function addisMonthRange(year: number, month: number): { start: Date; end: Date } {
  return {
    start: new Date(Date.UTC(year, month - 1, 1) - OFFSET_MS),
    end: new Date(Date.UTC(year, month, 1) - OFFSET_MS),
  };
}

export const addisToday = (now = new Date()): GregorianDate => addisLocalDate(now);

export function addDays(d: GregorianDate, n: number): GregorianDate {
  const t = new Date(Date.UTC(d.year, d.month - 1, d.day + n));
  return { year: t.getUTCFullYear(), month: t.getUTCMonth() + 1, day: t.getUTCDate() };
}

/** Dual-calendar presentation object returned by the API next to every canonical instant. */
export function dualDate(instant: Date) {
  const g = addisLocalDate(instant);
  const local = new Date(instant.getTime() + OFFSET_MS);
  const e = toEthiopian(g);
  const clock = ethiopianClock(local.getUTCHours(), local.getUTCMinutes());
  return {
    utc: instant.toISOString(),
    gregorian: `${g.year}-${String(g.month).padStart(2, '0')}-${String(g.day).padStart(2, '0')}`,
    localTime: `${String(local.getUTCHours()).padStart(2, '0')}:${String(local.getUTCMinutes()).padStart(2, '0')}`,
    ethiopian: { ...e, formattedAm: formatEthiopian(e, 'am'), formattedEn: formatEthiopian(e, 'en') },
    ethiopianClock: clock,
  };
}
