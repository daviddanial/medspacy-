/**
 * Fix 03 — vehicle half-day slots. PURE (unit-tested).
 *
 * Model: every active vehicle has two slots per day — MORNING and AFTERNOON. A booking reserves
 * one or both slots of one vehicle on one or more days. Capacity is therefore
 * `2 × (active vehicles not blocked that day)` and updates by itself when a truck is added,
 * blocked for maintenance or deactivated ("modular").
 */
import { addDays } from '../../lib/business-time.js';
import { ethiopianToJdn, jdnToGregorian, daysInEthiopianMonth, gregorianToJdn, type GregorianDate } from '../../lib/ethiopian-calendar.js';

export const SLOT_PARTS = ['MORNING', 'AFTERNOON'] as const;
export type SlotPart = (typeof SLOT_PARTS)[number];

/** Addis wall-clock windows (settings `booking.slot_windows`). */
export interface SlotWindows { MORNING: { start: string; end: string }; AFTERNOON: { start: string; end: string } }
export const DEFAULT_WINDOWS: SlotWindows = { MORNING: { start: '07:00', end: '12:30' }, AFTERNOON: { start: '13:00', end: '18:30' } };

const OFFSET_MS = 3 * 3600_000;
const hm = (s: string) => s.split(':').map(Number) as [number, number];

/** UTC instants of a slot (or a contiguous run of slots) on an Addis-local date. */
export function slotRange(date: GregorianDate, parts: SlotPart[], w: SlotWindows = DEFAULT_WINDOWS): { start: Date; end: Date } {
  const sorted = [...new Set(parts)].sort((a, b) => SLOT_PARTS.indexOf(a) - SLOT_PARTS.indexOf(b));
  if (!sorted.length) throw new Error('At least one slot');
  const [sh, sm] = hm(w[sorted[0]!].start);
  const [eh, em] = hm(w[sorted[sorted.length - 1]!].end);
  return {
    start: new Date(Date.UTC(date.year, date.month - 1, date.day, sh, sm) - OFFSET_MS),
    end: new Date(Date.UTC(date.year, date.month - 1, date.day, eh, em) - OFFSET_MS),
  };
}

export type DayLevel = 'FREE' | 'PARTIAL' | 'FULL' | 'NO_CAPACITY';

export interface DayHeat {
  date: string; // YYYY-MM-DD (Gregorian, Addis local)
  capacity: { MORNING: number; AFTERNOON: number }; // usable vehicles
  booked: { MORNING: number; AFTERNOON: number };
  free: { MORNING: number; AFTERNOON: number };
  level: DayLevel;
  /** 0..1 share of booked slots — for colour intensity / accessibility text. */
  ratio: number;
}

/** Heat level of a day: none booked → FREE, every usable slot booked → FULL, otherwise PARTIAL. */
export function dayLevel(capacity: number, booked: number): DayLevel {
  if (capacity <= 0) return 'NO_CAPACITY';
  if (booked <= 0) return 'FREE';
  return booked >= capacity ? 'FULL' : 'PARTIAL';
}

export interface VehicleRow { id: string; activeFrom?: string | null; activeTo?: string | null }
export interface BlockRow { vehicleId: string; fromDate: string; toDate: string; part?: SlotPart | null }
export interface BookingRow { vehicleId: string; date: string; part: SlotPart }

export const ymd = (d: GregorianDate) => `${d.year}-${String(d.month).padStart(2, '0')}-${String(d.day).padStart(2, '0')}`;

/**
 * Builds the heat map for a list of days from raw rows (one SQL round-trip each in the service).
 * A booking on a blocked vehicle still counts as booked (the dispatcher must move it — flagged elsewhere).
 */
export function computeHeat(days: GregorianDate[], vehicles: VehicleRow[], blocks: BlockRow[], bookings: BookingRow[]): DayHeat[] {
  const bookedBy = new Map<string, Set<string>>(); // date|part -> vehicleIds
  for (const b of bookings) {
    const k = `${b.date}|${b.part}`;
    if (!bookedBy.has(k)) bookedBy.set(k, new Set());
    bookedBy.get(k)!.add(b.vehicleId);
  }
  return days.map((g) => {
    const date = ymd(g);
    const out = { capacity: { MORNING: 0, AFTERNOON: 0 }, booked: { MORNING: 0, AFTERNOON: 0 }, free: { MORNING: 0, AFTERNOON: 0 } };
    for (const part of SLOT_PARTS) {
      const booked = bookedBy.get(`${date}|${part}`) ?? new Set<string>();
      for (const v of vehicles) {
        if ((v.activeFrom && date < v.activeFrom) || (v.activeTo && date > v.activeTo)) continue;
        const blocked = blocks.some((b) => b.vehicleId === v.id && b.fromDate <= date && date <= b.toDate && (!b.part || b.part === part));
        if (blocked && !booked.has(v.id)) continue;
        out.capacity[part]++;
        if (booked.has(v.id)) out.booked[part]++;
      }
      out.free[part] = out.capacity[part] - out.booked[part];
    }
    const cap = out.capacity.MORNING + out.capacity.AFTERNOON;
    const bk = out.booked.MORNING + out.booked.AFTERNOON;
    return { date, ...out, level: dayLevel(cap, bk), ratio: cap ? Math.round((bk / cap) * 100) / 100 : 0 };
  });
}

/** Days of an Ethiopian month (Pagume = month 13 has 5 or 6 days) as Gregorian dates. */
export function ethiopianMonthDays(year: number, month: number): GregorianDate[] {
  const first = ethiopianToJdn({ year, month, day: 1 });
  return Array.from({ length: daysInEthiopianMonth(year, month) }, (_, i) => jdnToGregorian(first + i));
}

export function gregorianMonthDays(year: number, month: number): GregorianDate[] {
  const first: GregorianDate = { year, month, day: 1 };
  const out: GregorianDate[] = [];
  for (let d = first; d.month === month; d = addDays(d, 1)) out.push(d);
  return out;
}

/** Consecutive dates [from..to] inclusive (multi-day bookings, e.g. intercity). */
export function dateSpan(from: GregorianDate, to: GregorianDate): GregorianDate[] {
  const n = gregorianToJdn(to) - gregorianToJdn(from);
  if (n < 0 || n > 31) throw new Error('A booking can span 1 to 32 days');
  return Array.from({ length: n + 1 }, (_, i) => addDays(from, i));
}

/**
 * Backfill rule for bookings made before slots existed: which half-days does a time window use?
 * Starts before 12:30 and ends by 13:00 → MORNING; starts at/after 12:30 → AFTERNOON; else both.
 */
export function partsForWindow(start: Date, end: Date): SlotPart[] {
  const local = (d: Date) => { const l = new Date(d.getTime() + OFFSET_MS); return l.getUTCHours() * 60 + l.getUTCMinutes(); };
  const s = local(start), e = local(end);
  const sameDay = Math.floor((start.getTime() + OFFSET_MS) / 86400_000) === Math.floor((end.getTime() + OFFSET_MS - 1) / 86400_000);
  if (sameDay && s < 12 * 60 + 30 && e <= 13 * 60) return ['MORNING'];
  if (sameDay && s >= 12 * 60 + 30) return ['AFTERNOON'];
  return ['MORNING', 'AFTERNOON'];
}
