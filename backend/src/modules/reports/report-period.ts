/**
 * Fix 04 — report periods: DAY / WEEK / MONTH / YEAR, in Ethiopian or Gregorian calendar,
 * evaluated as Addis Ababa calendar days. PURE (unit-tested; mirrored in Flutter report_period.dart).
 *
 *   DAY    one Addis-local day
 *   WEEK   Monday → Sunday (weekStart configurable)
 *   MONTH  Ethiopian month (30 days, Pagume 5/6) or Gregorian month
 *   YEAR   Ethiopian year (Meskerem 1 → Pagume end) or Gregorian year
 */
import { addDays } from '../../lib/business-time.js';
import {
  ETHIOPIAN_MONTHS_AM, ETHIOPIAN_MONTHS_EN, daysInEthiopianMonth, ethiopianToJdn, gregorianToJdn, jdnToGregorian, toEthiopian,
  type GregorianDate,
} from '../../lib/ethiopian-calendar.js';

export const GRANULARITIES = ['DAY', 'WEEK', 'MONTH', 'YEAR'] as const;
export type Granularity = (typeof GRANULARITIES)[number];
export type CalendarKind = 'ETHIOPIAN' | 'GREGORIAN';

export interface Period {
  granularity: Granularity;
  calendar: CalendarKind;
  start: GregorianDate; // inclusive
  endExclusive: GregorianDate;
  key: string; // stable id, e.g. 2026-11-22, W2026-11-16, ET2019-03, G2026
  label: { en: string; am: string };
  short: { en: string; am: string }; // chart axis
}

const GREG_EN = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const pad = (n: number) => String(n).padStart(2, '0');
export const ymd = (d: GregorianDate) => `${d.year}-${pad(d.month)}-${pad(d.day)}`;
const jdn = gregorianToJdn;
/** ISO weekday 1 = Monday … 7 = Sunday. */
const weekday = (d: GregorianDate) => ((jdn(d) % 7) + 7) % 7 + 1;
const etLabel = (d: GregorianDate, loc: 'en' | 'am') => { const e = toEthiopian(d); return `${(loc === 'am' ? ETHIOPIAN_MONTHS_AM : ETHIOPIAN_MONTHS_EN)[e.month - 1]} ${e.day}`; };
const gLabel = (d: GregorianDate) => `${GREG_EN[d.month - 1]!.slice(0, 3)} ${d.day}`;

export function periodContaining(date: GregorianDate, g: Granularity, cal: CalendarKind, weekStart = 1): Period {
  switch (g) {
    case 'DAY': {
      const e = toEthiopian(date);
      return {
        granularity: g, calendar: cal, start: date, endExclusive: addDays(date, 1), key: ymd(date),
        label: cal === 'ETHIOPIAN'
          ? { en: `${ETHIOPIAN_MONTHS_EN[e.month - 1]} ${e.day}, ${e.year} (${ymd(date)})`, am: `${ETHIOPIAN_MONTHS_AM[e.month - 1]} ${e.day}, ${e.year}` }
          : { en: `${gLabel(date)}, ${date.year}`, am: `${gLabel(date)}, ${date.year}` },
        short: cal === 'ETHIOPIAN' ? { en: `${e.day}`, am: `${e.day}` } : { en: `${date.day}`, am: `${date.day}` },
      };
    }
    case 'WEEK': {
      const start = addDays(date, -((weekday(date) - weekStart + 7) % 7));
      const last = addDays(start, 6);
      const label = cal === 'ETHIOPIAN'
        ? { en: `${etLabel(start, 'en')} – ${etLabel(last, 'en')}, ${toEthiopian(last).year}`, am: `${etLabel(start, 'am')} – ${etLabel(last, 'am')}, ${toEthiopian(last).year}` }
        : { en: `${gLabel(start)} – ${gLabel(last)}, ${last.year}`, am: `${gLabel(start)} – ${gLabel(last)}, ${last.year}` };
      const s = cal === 'ETHIOPIAN' ? etLabel(start, 'en') : gLabel(start);
      return { granularity: g, calendar: cal, start, endExclusive: addDays(start, 7), key: `W${ymd(start)}`, label, short: { en: s, am: cal === 'ETHIOPIAN' ? etLabel(start, 'am') : s } };
    }
    case 'MONTH': {
      if (cal === 'GREGORIAN') {
        const start = { year: date.year, month: date.month, day: 1 };
        const endExclusive = date.month === 12 ? { year: date.year + 1, month: 1, day: 1 } : { year: date.year, month: date.month + 1, day: 1 };
        const name = `${GREG_EN[date.month - 1]} ${date.year}`;
        return { granularity: g, calendar: cal, start, endExclusive, key: `G${date.year}-${pad(date.month)}`, label: { en: name, am: name }, short: { en: GREG_EN[date.month - 1]!.slice(0, 3), am: GREG_EN[date.month - 1]!.slice(0, 3) } };
      }
      const e = toEthiopian(date);
      const first = ethiopianToJdn({ year: e.year, month: e.month, day: 1 });
      return {
        granularity: g, calendar: cal, start: jdnToGregorian(first), endExclusive: jdnToGregorian(first + daysInEthiopianMonth(e.year, e.month)),
        key: `ET${e.year}-${pad(e.month)}`,
        label: { en: `${ETHIOPIAN_MONTHS_EN[e.month - 1]} ${e.year}`, am: `${ETHIOPIAN_MONTHS_AM[e.month - 1]} ${e.year}` },
        short: { en: ETHIOPIAN_MONTHS_EN[e.month - 1]!.slice(0, 3), am: ETHIOPIAN_MONTHS_AM[e.month - 1]! },
      };
    }
    case 'YEAR': {
      if (cal === 'GREGORIAN') {
        return { granularity: g, calendar: cal, start: { year: date.year, month: 1, day: 1 }, endExclusive: { year: date.year + 1, month: 1, day: 1 }, key: `G${date.year}`, label: { en: `${date.year}`, am: `${date.year}` }, short: { en: `${date.year}`, am: `${date.year}` } };
      }
      const y = toEthiopian(date).year;
      return {
        granularity: g, calendar: cal, start: jdnToGregorian(ethiopianToJdn({ year: y, month: 1, day: 1 })), endExclusive: jdnToGregorian(ethiopianToJdn({ year: y + 1, month: 1, day: 1 })),
        key: `ET${y}`, label: { en: `${y} E.C.`, am: `${y} ዓ.ም.` }, short: { en: `${y}`, am: `${y}` },
      };
    }
  }
}

/** The period n steps before/after p (n may be negative). */
export function shiftPeriod(p: Period, n: number): Period {
  let cur = p;
  for (let i = 0; i < Math.abs(n); i++) cur = periodContaining(n > 0 ? cur.endExclusive : addDays(cur.start, -1), p.granularity, p.calendar);
  return cur;
}

/** The last `count` periods ending with p (oldest first) — the bar chart. */
export function lastPeriods(p: Period, count: number): Period[] {
  const out = [p];
  while (out.length < count) out.unshift(shiftPeriod(out[0]!, -1));
  return out;
}

/** Default bar count per granularity: 14 days, 12 weeks, 12 months, 5 years. */
export const DEFAULT_SERIES: Record<Granularity, number> = { DAY: 14, WEEK: 12, MONTH: 12, YEAR: 5 };

/** UTC [start, end) instants of a period (Addis local midnight boundaries). */
export function periodInstants(p: Period): { start: Date; end: Date } {
  const at = (d: GregorianDate) => new Date(Date.UTC(d.year, d.month - 1, d.day) - 3 * 3600_000);
  return { start: at(p.start), end: at(p.endExclusive) };
}
