/**
 * Fix 06 — the calendar and the appointment list are ONE source of truth.
 *
 * v1.6 bug: the booking calendar read only `vehicle_slot_bookings`. Appointments created with a plain
 * time (`when`, e.g. from the old dialog) or before Fix 03 had no slot rows, so a PENDING appointment
 * on Hidar 12 was in the Appointments list but invisible on the calendar.
 * Now every non-deleted appointment shows on the day of its Addis-local start (and on every day it
 * holds a truck), with a flag when it still needs a truck.
 */
import { Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma.js';
import { addisDayRange, addisToday, dualDate } from '../../lib/business-time.js';
import { money, toMoneyString } from '../../lib/money.js';
import { partsForWindow } from './day-slots.js';

export const ACTIVE_APPOINTMENT = ['PENDING', 'CONFIRMED', 'RESCHEDULED'] as const;
const isActive = (s: string) => (ACTIVE_APPOINTMENT as readonly string[]).includes(s);

/** What the card offers. Pure — unit-tested. */
export function cardActions(a: { status: string; hasTruck: boolean; jobNumber: string | null; jobStatus?: string | null; autoCloseKind?: string | null }) {
  // Fix 14: Edit / Delete until the move starts (an auto-cancelled booking can still be moved to a new day)
  const jobOpen = a.jobStatus == null || ['BOOKED', 'CONFIRMED', 'ASSIGNED'].includes(a.jobStatus);
  const editable = jobOpen && (isActive(a.status) || a.status === 'CONVERTED_TO_JOB' || (a.status === 'CANCELLED' && a.autoCloseKind === 'AUTO_CANCELLED_NOT_STARTED'));
  return {
    confirm: a.status === 'PENDING' || a.status === 'RESCHEDULED',
    assignTruck: isActive(a.status) && !a.hasTruck,
    openJob: a.jobNumber !== null,
    edit: editable,
    delete: editable,
  };
}

/**
 * Fix 14 — when do the drivers get it? Drivers accept a booking on its day only, once confirmed.
 *  TAKEN        a driver has it
 *  TODAY        confirmed, today: on every driver's phone now, nobody accepted yet
 *  ON_ITS_DAY   confirmed, a later day: goes to the drivers on that day
 *  NEEDS_CONFIRM not confirmed: drivers get it on its day once it is confirmed
 *  null         closed / cancelled / day passed
 */
export function driverOffer(a: { status: string; jobStatus: string | null; hasDriver: boolean; start: Date; end: Date }, today: { start: Date; end: Date }, now = new Date()) {
  if (a.hasDriver) return 'TAKEN' as const;
  const open = a.jobStatus ? ['BOOKED', 'CONFIRMED', 'ASSIGNED'].includes(a.jobStatus) : isActive(a.status);
  if (!open || a.end <= now) return null;
  if (!a.jobStatus && a.status !== 'CONFIRMED') return 'NEEDS_CONFIRM' as const;
  if (a.start >= today.start && a.start < today.end) return 'TODAY' as const;
  return a.start >= today.end ? ('ON_ITS_DAY' as const) : null;
}

/** Sort: needs attention first (no truck), then by time; closed ones (cancelled/completed) last. */
export function cardOrder(a: { status: string; hasTruck: boolean; start: Date }, b: { status: string; hasTruck: boolean; start: Date }) {
  const rank = (x: { status: string; hasTruck: boolean }) => (!isActive(x.status) && x.status !== 'CONVERTED_TO_JOB' ? 2 : 0);
  return rank(a) - rank(b) || a.start.getTime() - b.start.getTime();
}

export interface DayCounts { total: number; waiting: number; needsTruck: number }

/** Per Addis day in [from, to]: appointments (not cancelled), waiting for confirmation, without a truck. */
export async function appointmentCountsByDay(from: string, to: string): Promise<Map<string, DayCounts>> {
  const rows = await prisma.$queryRaw<{ day: string; total: number; waiting: number; needs_truck: number }[]>(Prisma.sql`
    SELECT a.d::text AS day,
           COUNT(*)::int AS total,
           COUNT(*) FILTER (WHERE a.status IN ('PENDING', 'RESCHEDULED'))::int AS waiting,
           COUNT(*) FILTER (WHERE a.status IN ('PENDING', 'CONFIRMED', 'RESCHEDULED') AND NOT EXISTS (
             SELECT 1 FROM vehicle_slot_bookings s WHERE s.appointment_id = a.id AND s.released_at IS NULL))::int AS needs_truck
    FROM (SELECT id, status, (scheduled_start AT TIME ZONE 'Africa/Addis_Ababa')::date AS d FROM appointments
          WHERE deleted_at IS NULL AND status <> 'CANCELLED') a
    WHERE a.d BETWEEN ${from}::date AND ${to}::date
    GROUP BY a.d`);
  return new Map(rows.map((r) => [r.day, { total: r.total, waiting: r.waiting, needsTruck: r.needs_truck }]));
}

/** The cards under the truck board for one day — same data the Appointments list shows. */
export async function dayAppointments(date: string) {
  const [year, month, day] = date.split('-').map(Number) as [number, number, number];
  const { start, end } = addisDayRange({ year, month, day });
  const slotHolders = await prisma.vehicleSlotBooking.findMany({ where: { releasedAt: null, serviceDate: new Date(date) }, select: { appointmentId: true } });
  const appts = await prisma.appointment.findMany({
    where: { deletedAt: null, OR: [{ scheduledStart: { gte: start, lt: end } }, { id: { in: slotHolders.map((s) => s.appointmentId) } }] },
    include: {
      customer: { select: { fullName: true, primaryPhone: true } },
      job: {
        select: {
          id: true, number: true, status: true, autoCloseKind: true,
          // Fix 13: who drives it
          assignments: { where: { role: 'DRIVER', status: { notIn: ['DECLINED', 'REMOVED'] } }, select: { employee: { select: { fullName: true } } } },
        },
      },
      slotBookings: { where: { releasedAt: null }, include: { vehicle: { select: { registrationNumber: true, name: true } } }, orderBy: [{ serviceDate: 'asc' }, { part: 'asc' }] },
    },
  });
  // Fix 13: the driver who accepted a booking that is not a job yet
  const planned = new Map((await prisma.employee.findMany({
    where: { id: { in: appts.map((a) => a.plannedDriverId).filter((x): x is string => !!x) } }, select: { id: true, fullName: true },
  })).map((e) => [e.id, e.fullName]));
  const locs = new Map((await prisma.location.findMany({
    where: { id: { in: appts.flatMap((a) => [a.pickupLocationId, a.destinationLocationId]) } }, select: { id: true, addressText: true },
  })).map((l) => [l.id, l.addressText]));
  const now = new Date();
  const todayRange = addisDayRange(addisToday(now));
  return appts
    .map((a) => {
      const today = a.slotBookings.filter((s) => s.serviceDate.toISOString().slice(0, 10) === date);
      const hasTruck = a.slotBookings.length > 0;
      const jobNumber = a.job?.number ?? null;
      const offer = driverOffer({ status: a.status, jobStatus: a.job?.status ?? null, hasDriver: !!(a.job?.assignments.length || a.plannedDriverId), start: a.scheduledStart, end: a.scheduledEnd }, todayRange, now);
      return {
        sort: { status: a.status, hasTruck, start: a.scheduledStart },
        card: {
          id: a.id, number: a.number, status: a.status,
          customer: a.customer.fullName, phone: a.customer.primaryPhone,
          schedule: dualDate(a.scheduledStart),
          pickup: locs.get(a.pickupLocationId) ?? '', destination: locs.get(a.destinationLocationId) ?? '',
          estimatedPrice: toMoneyString(money(a.estimatedPrice.toString())),
          job: a.job ? { id: a.job.id, number: a.job.number, status: a.job.status } : null,
          // trucks on THIS day ("AA-3-12345 · Morning"); empty = not on the truck board
          trucks: today.map((s) => ({ vehicleId: s.vehicleId, registrationNumber: s.vehicle.registrationNumber, name: s.vehicle.name, part: s.part })),
          needsTruck: isActive(a.status) && !hasTruck,
          autoClosed: a.autoCloseKind ?? a.job?.autoCloseKind ?? null, // Fix 08: "closed automatically — day passed"
          suggestedParts: partsForWindow(a.scheduledStart, a.scheduledEnd), // the half-days "Assign truck" will reserve
          continuesFromEarlierDay: !(a.scheduledStart >= start && a.scheduledStart < end),
          actions: cardActions({ status: a.status, hasTruck, jobNumber, jobStatus: a.job?.status ?? null, autoCloseKind: a.autoCloseKind }),
          // Fix 13: every booking is offered to all drivers; this says who took it, or that nobody has yet
          driver: a.job?.assignments[0]?.employee.fullName ?? (a.plannedDriverId ? planned.get(a.plannedDriverId) ?? null : null),
          // Fix 14: true only while it is on the drivers' phones (confirmed, today, nobody accepted yet)
          driverOffer: offer,
          waitingForDriver: offer === 'TODAY',
        },
      };
    })
    .sort((x, y) => cardOrder(x.sort, y.sort))
    .map((x) => x.card);
}
