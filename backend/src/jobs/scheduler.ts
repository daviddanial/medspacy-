import cron from 'node-cron';
import { prisma } from '../lib/prisma.js';
import { logger } from '../lib/logger.js';
import { addisDayRange, addisToday } from '../lib/business-time.js';
import { getSetting } from '../modules/settings/settings.service.js';
import { notify } from '../modules/notifications/notification.service.js';
import { dailyClosing } from '../modules/reports/reports.service.js';
import { runAutoClose } from '../modules/jobs/auto-close.service.js';

const TZ = 'Africa/Addis_Ababa';
const safe = (name: string, fn: () => Promise<void>) => async () => {
  try { await fn(); } catch (err) { logger.error({ err, job: name }, 'Scheduled job failed'); }
};

/** Single-instance scheduler. If the API is scaled horizontally, guard each job with pg_try_advisory_lock. */
export function startScheduler() {
  // Fix 08: every 30 min (and once at start-up) close past days: not started → cancelled,
  // started / awaiting confirmation → completed. Idempotent, so a restart or a second run is harmless.
  const autoClose = safe('auto-close', async () => {
    const r = await runAutoClose();
    const n = r.cancelledAppointments.length + r.cancelledJobs.length + r.completedJobs.length + r.confirmedJobs.length;
    if (n) logger.info({ autoClose: r }, 'Past days closed automatically');
  });
  cron.schedule('*/30 * * * *', autoClose, { timezone: TZ });
  void autoClose();

  // Every 15 min: appointment reminders (default 24h before).
  cron.schedule('*/15 * * * *', safe('reminders', async () => {
    const hours = await getSetting<number>('notifications.reminder_hours_before', 24);
    const due = await prisma.appointment.findMany({
      where: { status: { in: ['CONFIRMED', 'RESCHEDULED'] }, reminderSentAt: null, scheduledStart: { lte: new Date(Date.now() + hours * 3600_000), gt: new Date() } },
      include: { customer: true },
    });
    const admins = await prisma.user.findMany({ where: { role: { code: 'ADMIN' }, status: 'ACTIVE' } });
    for (const a of due) {
      await prisma.$transaction(async (tx) => {
        for (const ad of admins) await notify(tx, ad.id, 'APPOINTMENT_UPCOMING', { customer: a.customer.fullName, time: a.scheduledStart.toISOString() });
        await tx.smsMessage.create({ data: { toPhone: a.customer.primaryPhone, template: 'REMINDER_24H', provider: 'queued', body: '', entityType: 'appointment', entityId: a.id } });
        await tx.appointment.update({ where: { id: a.id }, data: { reminderSentAt: new Date() } });
      });
    }
  }), { timezone: TZ });

  // Every 2 min: GPS staleness -> GPS_UNAVAILABLE alert for vehicles on active jobs.
  cron.schedule('*/2 * * * *', safe('gps-staleness', async () => {
    const offSec = await getSetting<number>('gps.offline_threshold_seconds', 900);
    const stale = await prisma.vehicle.findMany({
      where: { status: 'ON_JOB', OR: [{ lastLocationAt: null }, { lastLocationAt: { lt: new Date(Date.now() - offSec * 1000) } }] },
    });
    for (const v of stale) {
      const recent = await prisma.gpsAlert.findFirst({ where: { vehicleId: v.id, type: 'SIGNAL_LOST', occurredAt: { gte: new Date(Date.now() - 3600_000) } } });
      if (recent) continue;
      await prisma.gpsAlert.create({ data: { type: 'SIGNAL_LOST', vehicleId: v.id, occurredAt: new Date() } });
      const admins = await prisma.user.findMany({ where: { role: { code: 'ADMIN' }, status: 'ACTIVE' } });
      await prisma.$transaction(async (tx) => { for (const a of admins) await notify(tx, a.id, 'GPS_UNAVAILABLE', { vehicle: v.registrationNumber }); });
    }
  }), { timezone: TZ });

  // 20:00 daily: closing report for the owner.
  cron.schedule('0 20 * * *', safe('daily-closing', async () => {
    const report = await dailyClosing(addisDayRange(addisToday()));
    const admins = await prisma.user.findMany({ where: { role: { code: 'ADMIN' }, status: 'ACTIVE' } });
    await prisma.$transaction(async (tx) => {
      for (const a of admins) {
        await tx.notification.create({
          data: {
            userId: a.id, type: 'DAILY_SUMMARY',
            titleEn: 'Daily closing', bodyEn: `Revenue ${report.pnl.grossRevenue} ETB • Cash ${report.pnl.paymentsReceived} ETB • Expenses ${report.pnl.dailyExpenses} ETB`,
            titleAm: 'የዕለቱ ማጠቃለያ', bodyAm: `ገቢ ${report.pnl.grossRevenue} ብር • ጥሬ ገንዘብ ${report.pnl.paymentsReceived} ብር • ወጪ ${report.pnl.dailyExpenses} ብር`,
          },
        });
      }
    });
  }), { timezone: TZ });

  // 07:00 daily: vehicle documents / driver licences expiring, maintenance due, low stock.
  cron.schedule('0 7 * * *', safe('expiry-checks', async () => {
    const docs = await prisma.$queryRaw<{ id: string; registration_number: string }[]>`
      SELECT d.id, v.registration_number FROM vehicle_documents d JOIN vehicles v ON v.id = d.vehicle_id
      WHERE d.expires_at <= (now() AT TIME ZONE 'Africa/Addis_Ababa')::date + d.remind_days_before`;
    const admins = await prisma.user.findMany({ where: { role: { code: 'ADMIN' }, status: 'ACTIVE' } });
    await prisma.$transaction(async (tx) => { for (const d of docs) for (const a of admins) await notify(tx, a.id, 'DOCUMENT_EXPIRING', { vehicle: d.registration_number }); });
  }), { timezone: TZ });

  // 1st of month 01:00: create next GPS partition, drop partitions older than retention, purge idempotency keys > 30 days.
  cron.schedule('0 1 1 * *', safe('maintenance', async () => {
    await prisma.$executeRaw`SELECT ensure_gps_partition((date_trunc('month', now()) + interval '2 month')::date)`;
    const months = await getSetting<number>('gps.retention_months', 12);
    const cutoff = new Date(); cutoff.setUTCMonth(cutoff.getUTCMonth() - months);
    const parts = await prisma.$queryRaw<{ relname: string }[]>`
      SELECT c.relname FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_class p ON p.oid = i.inhparent WHERE p.relname = 'gps_locations'`;
    const cutoffName = `gps_locations_${cutoff.getUTCFullYear()}_${String(cutoff.getUTCMonth() + 1).padStart(2, '0')}`;
    for (const p of parts) if (/^gps_locations_\d{4}_\d{2}$/.test(p.relname) && p.relname < cutoffName) await prisma.$executeRawUnsafe(`DROP TABLE IF EXISTS "${p.relname}"`);
    await prisma.idempotencyKey.deleteMany({ where: { createdAt: { lt: new Date(Date.now() - 30 * 86400_000) } } });
  }), { timezone: TZ });
}
