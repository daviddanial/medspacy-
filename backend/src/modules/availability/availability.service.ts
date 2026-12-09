import type { Request } from 'express';
import { Prisma } from '@prisma/client';
import { prisma, type Tx } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { AppError, Conflict, NotFound } from '../../lib/errors.js';
import { toEthiopian, formatEthiopian, type GregorianDate } from '../../lib/ethiopian-calendar.js';
import { getSetting } from '../settings/settings.service.js';
import {
  SLOT_PARTS, DEFAULT_WINDOWS, computeHeat, ethiopianMonthDays, gregorianMonthDays, ymd,
  type SlotPart, type SlotWindows, type BookingRow, type BlockRow, type VehicleRow,
} from './day-slots.js';
import { appointmentCountsByDay, dayAppointments } from './day-appointments.js';

const parseYmd = (s: string): GregorianDate => {
  const [year, month, day] = s.split('-').map(Number) as [number, number, number];
  return { year, month, day };
};
const asDate = (g: GregorianDate) => new Date(Date.UTC(g.year, g.month - 1, g.day));
const isoDay = (d: Date) => d.toISOString().slice(0, 10);

export const slotWindows = () => getSetting<SlotWindows>('booking.slot_windows', DEFAULT_WINDOWS);

async function loadRows(from: string, to: string) {
  const [vehicles, blocks, bookings] = await Promise.all([
    prisma.vehicle.findMany({ where: { isActive: true, deletedAt: null, status: { not: 'INACTIVE' } }, select: { id: true, registrationNumber: true, name: true, type: true, capacityM3: true }, orderBy: { name: 'asc' } }),
    prisma.vehicleBlock.findMany({ where: { removedAt: null, fromDate: { lte: new Date(to) }, toDate: { gte: new Date(from) } } }),
    prisma.vehicleSlotBooking.findMany({ where: { releasedAt: null, serviceDate: { gte: new Date(from), lte: new Date(to) } } }),
  ]);
  return { vehicles, blocks, bookings };
}

/**
 * Month heat map. ONE request per month, no per-day calls. `calendar=ethiopian` returns the
 * 30 days of e.g. Hidar 2019 (or 5/6 days of Pagume); `gregorian` returns the Gregorian month.
 */
export async function monthHeat(calendar: 'ethiopian' | 'gregorian', year: number, month: number) {
  const days = calendar === 'ethiopian' ? ethiopianMonthDays(year, month) : gregorianMonthDays(year, month);
  const from = ymd(days[0]!), to = ymd(days[days.length - 1]!);
  const [{ vehicles, blocks, bookings }, counts] = await Promise.all([loadRows(from, to), appointmentCountsByDay(from, to)]);
  const heat = computeHeat(
    days,
    vehicles.map<VehicleRow>((v) => ({ id: v.id })),
    blocks.map<BlockRow>((b) => ({ vehicleId: b.vehicleId, fromDate: isoDay(b.fromDate), toDate: isoDay(b.toDate), part: b.part })),
    bookings.map<BookingRow>((b) => ({ vehicleId: b.vehicleId, date: isoDay(b.serviceDate), part: b.part })),
  );
  return {
    calendar, year, month, vehicles: vehicles.length,
    days: heat.map((h) => {
      const e = toEthiopian(parseYmd(h.date));
      // Fix 06: appointments of the day, incl. those not on a truck yet (they used to be invisible here)
      return { ...h, ethiopian: { ...e, label: formatEthiopian(e, 'am') }, appointments: counts.get(h.date) ?? { total: 0, waiting: 0, needsTruck: 0 } };
    }),
  };
}

type SlotState =
  | { state: 'FREE' }
  | { state: 'BLOCKED'; reason: string }
  | { state: 'BOOKED'; appointmentId: string; number: string; customer: string; status: string; jobNumber: string | null; blockedToo?: boolean };

/** One day, all vehicles × MORNING/AFTERNOON — the panel under the calendar. */
export async function dayBoard(date: string) {
  const { vehicles, blocks, bookings } = await loadRows(date, date);
  const appts = await prisma.appointment.findMany({
    where: { id: { in: bookings.map((b) => b.appointmentId) } },
    include: { customer: { select: { fullName: true, primaryPhone: true } }, job: { select: { number: true, status: true } } },
  });
  const byAppt = new Map(appts.map((a) => [a.id, a]));
  const [windows, cards] = await Promise.all([slotWindows(), dayAppointments(date)]);
  return {
    date, ethiopian: formatEthiopian(toEthiopian(parseYmd(date)), 'am'), windows,
    appointments: cards, // Fix 06: the cards for this date, shown under the truck board
    vehicles: vehicles.map((v) => {
      const slots = Object.fromEntries(SLOT_PARTS.map((part): [SlotPart, SlotState] => {
        const bk = bookings.find((b) => b.vehicleId === v.id && b.part === part);
        const bl = blocks.find((b) => b.vehicleId === v.id && (!b.part || b.part === part));
        if (bk) {
          const a = byAppt.get(bk.appointmentId);
          return [part, { state: 'BOOKED', appointmentId: bk.appointmentId, number: a?.number ?? '?', customer: a?.customer.fullName ?? '?', status: a?.job?.status ?? a?.status ?? '?', jobNumber: a?.job?.number ?? null, ...(bl ? { blockedToo: true } : {}) }];
        }
        if (bl) return [part, { state: 'BLOCKED', reason: bl.reason }];
        return [part, { state: 'FREE' }];
      })) as Record<SlotPart, SlotState>;
      return { vehicleId: v.id, registrationNumber: v.registrationNumber, name: v.name, type: v.type, slots };
    }),
  };
}

/** Free vehicles for the requested slots on every requested day (suggested on conflict). */
export async function freeVehicles(dates: GregorianDate[], parts: SlotPart[], excludeVehicleId?: string) {
  const from = ymd(dates[0]!), to = ymd(dates[dates.length - 1]!);
  const { vehicles, blocks, bookings } = await loadRows(from, to);
  return vehicles
    .filter((v) => v.id !== excludeVehicleId)
    .filter((v) => dates.every((d) => parts.every((p) => {
      const ds = ymd(d);
      const blocked = blocks.some((b) => b.vehicleId === v.id && isoDay(b.fromDate) <= ds && ds <= isoDay(b.toDate) && (!b.part || b.part === p));
      const taken = bookings.some((b) => b.vehicleId === v.id && isoDay(b.serviceDate) === ds && b.part === p);
      return !blocked && !taken;
    })))
    .map((v) => ({ vehicleId: v.id, registrationNumber: v.registrationNumber, name: v.name }));
}

/**
 * Reserve vehicle slots for an appointment inside the caller's transaction.
 * The partial UNIQUE index is the real guard (race-proof); a pre-check gives a friendly message
 * with alternative free vehicles.
 */
export async function reserveSlots(tx: Tx, req: Request, input: { appointmentId: string; vehicleId: string; dates: GregorianDate[]; parts: SlotPart[] }) {
  const v = await tx.vehicle.findUnique({ where: { id: input.vehicleId } });
  if (!v || !v.isActive || v.deletedAt || v.status === 'INACTIVE') throw NotFound('Vehicle');
  const dateObjs = input.dates.map(asDate);
  const blocked = await tx.vehicleBlock.findFirst({
    where: { vehicleId: v.id, removedAt: null, fromDate: { lte: dateObjs[dateObjs.length - 1]! }, toDate: { gte: dateObjs[0]! }, OR: [{ part: null }, { part: { in: input.parts } }] },
  });
  if (blocked) throw Conflict('VEHICLE_BLOCKED', `${v.registrationNumber} is not available: ${blocked.reason}`, { alternatives: await freeVehicles(input.dates, input.parts, v.id) });
  const taken = await tx.vehicleSlotBooking.findFirst({ where: { vehicleId: v.id, releasedAt: null, serviceDate: { in: dateObjs }, part: { in: input.parts } }, include: { appointment: { select: { number: true } } } });
  if (taken) {
    throw Conflict('SLOT_TAKEN', `${v.registrationNumber} ${taken.part === 'MORNING' ? 'morning' : 'afternoon'} of ${isoDay(taken.serviceDate)} is already booked (${taken.appointment.number})`,
      { alternatives: await freeVehicles(input.dates, input.parts, v.id) });
  }
  try {
    await tx.vehicleSlotBooking.createMany({
      data: dateObjs.flatMap((d) => input.parts.map((part) => ({ vehicleId: v.id, serviceDate: d, part, appointmentId: input.appointmentId, bookedById: req.user!.id }))),
    });
  } catch (e) {
    if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
      throw Conflict('SLOT_TAKEN', 'Another dispatcher just booked this slot. Pick another vehicle or time.', { alternatives: await freeVehicles(input.dates, input.parts, v.id) });
    }
    throw e;
  }
  await audit(tx, req, 'RESERVE_SLOTS', 'appointment', input.appointmentId, null, { vehicleId: v.id, dates: input.dates.map(ymd), parts: input.parts });
}

export async function releaseSlots(tx: Tx, appointmentId: string, reason: 'CANCELLED' | 'RESCHEDULED' | 'VEHICLE_CHANGED') {
  return tx.vehicleSlotBooking.updateMany({ where: { appointmentId, releasedAt: null }, data: { releasedAt: new Date(), releaseReason: reason } });
}

/** Block a vehicle (maintenance etc.). Returns bookings that now sit on a blocked truck. */
export async function blockVehicle(req: Request, vehicleId: string, input: { fromDate: string; toDate: string; part?: SlotPart; reason: string }) {
  if (input.toDate < input.fromDate) throw new AppError(422, 'BAD_RANGE', 'End date is before start date');
  return prisma.$transaction(async (tx) => {
    const block = await tx.vehicleBlock.create({ data: { vehicleId, fromDate: new Date(input.fromDate), toDate: new Date(input.toDate), part: input.part, reason: input.reason, createdById: req.user!.id } });
    const affected = await tx.vehicleSlotBooking.findMany({
      where: { vehicleId, releasedAt: null, serviceDate: { gte: new Date(input.fromDate), lte: new Date(input.toDate) }, ...(input.part ? { part: input.part } : {}) },
      include: { appointment: { select: { id: true, number: true } } },
    });
    await audit(tx, req, 'BLOCK_VEHICLE', 'vehicle', vehicleId, null, { ...input, affected: affected.length });
    return { block, affectedBookings: affected.map((a) => ({ appointmentId: a.appointment.id, number: a.appointment.number, date: isoDay(a.serviceDate), part: a.part })) };
  });
}
