/**
 * Fix 03 one-time backfill: reserve vehicle slots for FUTURE appointments created before slots existed.
 *   DATABASE_URL=... npx tsx scripts/backfill-slots.ts            (dry run: prints the plan)
 *   DATABASE_URL=... npx tsx scripts/backfill-slots.ts --apply    (writes)
 * Never fails on a conflict: it prints it so the dispatcher can move that booking.
 */
import { PrismaClient } from '@prisma/client';
import { partsForWindow } from '../src/modules/availability/day-slots.js';

const prisma = new PrismaClient();
const apply = process.argv.includes('--apply');
const OFFSET = 3 * 3600_000;
const addisDate = (d: Date) => new Date(new Date(d.getTime() + OFFSET).toISOString().slice(0, 10));

async function main() {
  const admin = await prisma.user.findFirst({ where: { role: { code: 'ADMIN' } }, select: { id: true } });
  const appts = await prisma.appointment.findMany({
    where: { deletedAt: null, status: { in: ['PENDING', 'CONFIRMED', 'RESCHEDULED', 'CONVERTED_TO_JOB'] }, scheduledEnd: { gt: new Date() }, slotBookings: { none: { releasedAt: null } } },
    include: { job: { select: { id: true, vehicleId: true, status: true } } },
    orderBy: { scheduledStart: 'asc' },
  });
  const report = { reserved: 0, conflicts: [] as string[], needsTruck: [] as string[] };
  for (const a of appts) {
    if (a.job && ['COMPLETED', 'CANCELLED'].includes(a.job.status)) continue;
    const vehicleId = a.job?.vehicleId ?? a.plannedVehicleId;
    if (!vehicleId) { report.needsTruck.push(a.number); continue; }
    const parts = partsForWindow(a.scheduledStart, a.scheduledEnd);
    const days: Date[] = [];
    for (let d = addisDate(a.scheduledStart); d <= addisDate(new Date(a.scheduledEnd.getTime() - 1)); d = new Date(d.getTime() + 86400_000)) days.push(d);
    const rows = days.flatMap((d) => parts.map((part) => ({ vehicleId, serviceDate: d, part, appointmentId: a.id, jobId: a.job?.id ?? null, bookedById: a.createdById ?? admin!.id })));
    const clash = await prisma.vehicleSlotBooking.findFirst({ where: { releasedAt: null, OR: rows.map((r) => ({ vehicleId: r.vehicleId, serviceDate: r.serviceDate, part: r.part })) }, include: { appointment: { select: { number: true } } } });
    if (clash) { report.conflicts.push(`${a.number} vs ${clash.appointment.number} on ${clash.serviceDate.toISOString().slice(0, 10)} ${clash.part}`); continue; }
    if (apply) await prisma.vehicleSlotBooking.createMany({ data: rows });
    report.reserved++;
  }
  console.log(JSON.stringify({ mode: apply ? 'APPLIED' : 'DRY RUN', ...report }, null, 2));
}

main().finally(() => prisma.$disconnect());
