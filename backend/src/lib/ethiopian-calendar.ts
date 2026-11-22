/**
 * Ethiopian <-> Gregorian calendar conversion (Amete Mihret era).
 *
 * RULES
 *  - The database stores ONE canonical instant (timestamptz, UTC).
 *  - Ethiopian and Gregorian representations are DERIVED, never stored independently.
 *  - Business dates are evaluated in Africa/Addis_Ababa (UTC+3, no DST).
 *
 * Algorithm: Julian Day Number (JDN) pivot.
 *  Ethiopian year has 12 months x 30 days + Pagume (5 days, 6 in a leap year).
 *  An Ethiopian year Y is a leap year when Y % 4 === 3.
 *
 * Keep this file byte-for-byte equivalent in logic to
 * flutter/lib/core/calendar/ethiopian_date.dart — both are covered by the same test vectors.
 */

export const ETHIOPIAN_EPOCH_JDN = 1723856; // Amete Mihret offset
export const ADDIS_ABABA_OFFSET_MINUTES = 180;

export interface EthiopianDate {
  year: number;
  month: number; // 1..13 (13 = Pagume)
  day: number; // 1..30 (1..5/6 for Pagume)
}

export interface GregorianDate {
  year: number;
  month: number; // 1..12
  day: number;
}

const floorDiv = (a: number, b: number): number => Math.floor(a / b);
const mod = (a: number, b: number): number => a - b * Math.floor(a / b);

export const ETHIOPIAN_MONTHS_AM = [
  'መስከረም', 'ጥቅምት', 'ኅዳር', 'ታኅሣሥ', 'ጥር', 'የካቲት',
  'መጋቢት', 'ሚያዝያ', 'ግንቦት', 'ሰኔ', 'ሐምሌ', 'ነሐሴ', 'ጳጉሜ',
] as const;

export const ETHIOPIAN_MONTHS_EN = [
  'Meskerem', 'Tikimt', 'Hidar', 'Tahsas', 'Tir', 'Yekatit',
  'Megabit', 'Miyazya', 'Ginbot', 'Sene', 'Hamle', 'Nehase', 'Pagume',
] as const;

export function isEthiopianLeapYear(year: number): boolean {
  return mod(year, 4) === 3;
}

export function daysInEthiopianMonth(year: number, month: number): number {
  if (month < 1 || month > 13) throw new RangeError(`Invalid Ethiopian month ${month}`);
  if (month <= 12) return 30;
  return isEthiopianLeapYear(year) ? 6 : 5;
}

export function assertValidEthiopian(d: EthiopianDate): void {
  if (!Number.isInteger(d.year) || d.year < 1) throw new RangeError('Invalid Ethiopian year');
  const max = daysInEthiopianMonth(d.year, d.month);
  if (!Number.isInteger(d.day) || d.day < 1 || d.day > max) {
    throw new RangeError(`Invalid day ${d.day} for Ethiopian ${d.year}-${d.month} (max ${max})`);
  }
}

export function ethiopianToJdn({ year, month, day }: EthiopianDate): number {
  return ETHIOPIAN_EPOCH_JDN + 365 + 365 * (year - 1) + floorDiv(year, 4) + 30 * month + day - 31;
}

export function jdnToEthiopian(jdn: number): EthiopianDate {
  const r = mod(jdn - ETHIOPIAN_EPOCH_JDN, 1461);
  const n = mod(r, 365) + 365 * floorDiv(r, 1460);
  const year = 4 * floorDiv(jdn - ETHIOPIAN_EPOCH_JDN, 1461) + floorDiv(r, 365) - floorDiv(r, 1460);
  const month = floorDiv(n, 30) + 1;
  const day = mod(n, 30) + 1;
  return { year, month, day };
}

export function gregorianToJdn({ year, month, day }: GregorianDate): number {
  const a = floorDiv(14 - month, 12);
  const y = year + 4800 - a;
  const m = month + 12 * a - 3;
  return day + floorDiv(153 * m + 2, 5) + 365 * y + floorDiv(y, 4) - floorDiv(y, 100) + floorDiv(y, 400) - 32045;
}

export function jdnToGregorian(jdn: number): GregorianDate {
  const a = jdn + 32044;
  const b = floorDiv(4 * a + 3, 146097);
  const c = a - floorDiv(146097 * b, 4);
  const d = floorDiv(4 * c + 3, 1461);
  const e = c - floorDiv(1461 * d, 4);
  const m = floorDiv(5 * e + 2, 153);
  const day = e - floorDiv(153 * m + 2, 5) + 1;
  const month = m + 3 - 12 * floorDiv(m, 10);
  const year = 100 * b + d - 4800 + floorDiv(m, 10);
  return { year, month, day };
}

export const toEthiopian = (g: GregorianDate): EthiopianDate => jdnToEthiopian(gregorianToJdn(g));

export function toGregorian(e: EthiopianDate): GregorianDate {
  assertValidEthiopian(e);
  return jdnToGregorian(ethiopianToJdn(e));
}

/** Business-local (Addis Ababa) Gregorian date for a canonical UTC instant. */
export function addisLocalDate(instant: Date): GregorianDate {
  const shifted = new Date(instant.getTime() + ADDIS_ABABA_OFFSET_MINUTES * 60_000);
  return { year: shifted.getUTCFullYear(), month: shifted.getUTCMonth() + 1, day: shifted.getUTCDate() };
}

/** Build the canonical UTC instant from an Ethiopian date + Addis wall-clock time (24h). */
export function instantFromEthiopian(e: EthiopianDate, hour: number, minute: number): Date {
  const g = toGregorian(e);
  return new Date(Date.UTC(g.year, g.month - 1, g.day, hour, minute) - ADDIS_ABABA_OFFSET_MINUTES * 60_000);
}

/**
 * Ethiopian traditional clock: the day starts at 06:00 ("1 o'clock" = 07:00).
 * 08:30 Addis time => 2:30 (ጠዋት / morning).
 */
export function ethiopianClock(hour24: number, minute: number): { hour: number; minute: number; period: 'night' | 'morning' | 'afternoon' | 'evening' } {
  const h = mod(hour24 - 6, 12) || 12;
  const period = hour24 >= 6 && hour24 < 12 ? 'morning' : hour24 >= 12 && hour24 < 18 ? 'afternoon' : hour24 >= 18 && hour24 < 24 ? 'evening' : 'night';
  return { hour: h, minute, period };
}

export function formatEthiopian(e: EthiopianDate, locale: 'am' | 'en' = 'am'): string {
  const names = locale === 'am' ? ETHIOPIAN_MONTHS_AM : ETHIOPIAN_MONTHS_EN;
  return `${names[e.month - 1]} ${e.day}, ${e.year}`;
}

/**
 * Ethiopian fiscal year (government/budget year): Hamle 1 -> Sene 30.
 * EFY 2017 runs Hamle 1, 2016 E.C. (2024-07-08) to Sene 30, 2017 E.C. (2025-07-07).
 */
export function ethiopianFiscalYearRange(efy: number): { start: GregorianDate; endInclusive: GregorianDate } {
  return {
    start: toGregorian({ year: efy - 1, month: 11, day: 1 }),
    endInclusive: toGregorian({ year: efy, month: 10, day: 30 }),
  };
}
