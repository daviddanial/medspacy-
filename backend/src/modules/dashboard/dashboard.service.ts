import { prisma } from '../../lib/prisma.js';
import { addDays, addisDayRange, addisMonthRange, addisToday, dualDate } from '../../lib/business-time.js';
import { money, sum, toMoneyString } from '../../lib/money.js';
import { can } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import type { AuthUser } from '../../middleware/auth.js';
import { profitAndLoss } from '../reports/reports.service.js';
import { getSetting } from '../settings/settings.service.js';
import { BUCKET_OF, JOB_BUCKETS, statusesIn, type JobBucket } from '../jobs/job-buckets.js';
import type { JobStatus } from '../jobs/job-state-machine.js';

/**
 * Fix 01 — ONE dashboard endpoint, shaped by permission:
 *  - `operations` for every office role with dashboard.ops.read (dispatcher, accountant, admin);
 *  - `finance`    ONLY with dashboard.finance.read (ADMIN by default). The key is absent otherwise —
 *                 the server never sends money figures that the app would merely hide.
 * Every counter carries `list`: the exact filter the app uses to open the matching list, so the
 * number on the card and the number of rows in the list are always the same.
 */
export async function buildDashboard(user: AuthUser, now = new Date()) {
  const today = addisToday(now);
  const todayR = addisDayRange(today);
  const yestR = addisDayRange(addDays(today, -1));
  const monthR = addisMonthRange(today.year, today.month);
  const liveSec = await getSetting<number>('gps.live_threshold_seconds', 120);
  const liveSince = new Date(now.getTime() - liveSec * 1000);
  const todayIso = (d: Date) => d.toISOString();

  const [byStatus, scheduledToday, lateToStart, upcoming, nextAppt, completedMonth, completedToday, completedYesterday, oldestWaiting, inProgressJobs, missingPins] =
    await Promise.all([
      prisma.movingJob.groupBy({ by: ['status'], where: { deletedAt: null }, _count: { _all: true } }),
      prisma.movingJob.count({ where: { deletedAt: null, scheduledStart: { gte: todayR.start, lt: todayR.end }, status: { not: 'CANCELLED' } } }),
      prisma.movingJob.count({ where: { deletedAt: null, status: { in: statusesIn('SCHEDULED') }, scheduledStart: { lt: new Date(now.getTime() - 30 * 60_000) } } }),
      prisma.appointment.count({ where: { deletedAt: null, status: { in: ['PENDING', 'CONFIRMED', 'RESCHEDULED'] }, scheduledStart: { gte: now } } }),
      prisma.appointment.findFirst({ where: { deletedAt: null, status: { in: ['PENDING', 'CONFIRMED', 'RESCHEDULED'] }, scheduledStart: { gte: now } }, orderBy: { scheduledStart: 'asc' }, include: { customer: { select: { fullName: true } } } }),
      prisma.movingJob.count({ where: { status: 'COMPLETED', completedAt: { gte: monthR.start, lt: monthR.end } } }),
      prisma.movingJob.count({ where: { status: 'COMPLETED', completedAt: { gte: todayR.start, lt: todayR.end } } }),
      prisma.movingJob.count({ where: { status: 'COMPLETED', completedAt: { gte: yestR.start, lt: yestR.end } } }),
      prisma.movingJob.findFirst({ where: { status: 'PENDING_APPROVAL' }, orderBy: { completedAt: 'asc' }, select: { completedAt: true } }),
      prisma.movingJob.findMany({
        where: { deletedAt: null, status: { in: statusesIn('IN_PROGRESS') } },
        select: {
          id: true, number: true, status: true, customer: { select: { fullName: true } },
          vehicle: { select: { id: true, name: true, registrationNumber: true, lastLocationAt: true } },
          assignments: { where: { role: 'DRIVER', status: { notIn: ['DECLINED', 'REMOVED'] } }, take: 1, select: { employee: { select: { fullName: true } } } },
          trackingSessions: { orderBy: { startedAt: 'desc' }, take: 1, select: { status: true, endReason: true, endedAt: true, startedAt: true } },
        },
      }),
      prisma.$queryRaw<{ n: number }[]>`
        SELECT COUNT(*)::int AS n FROM moving_jobs j
        JOIN locations p ON p.id = j.pickup_location_id JOIN locations d ON d.id = j.destination_location_id
        WHERE j.deleted_at IS NULL AND j.status NOT IN ('COMPLETED','CANCELLED')
          AND (p.latitude IS NULL OR d.latitude IS NULL)`,
    ]);

  const buckets = Object.fromEntries(JOB_BUCKETS.map((b) => [b, 0])) as Record<JobBucket, number>;
  for (const row of byStatus) buckets[BUCKET_OF[row.status as JobStatus]] += row._count._all;
  const withoutGpsJobs = inProgressJobs.filter((j) => !j.vehicle?.lastLocationAt || j.vehicle.lastLocationAt < liveSince);
  const withoutGps = withoutGpsJobs.length;
  // Fix 11: WHY each running job has no live position, in words the office can act on.
  const gpsProblems = withoutGpsJobs.map((j) => {
    const sess = j.trackingSessions[0];
    const reason = !j.vehicle ? 'NO_TRUCK' : !sess ? 'NOT_SHARING' : sess.status === 'ENDED' ? 'STOPPED' : j.vehicle.lastLocationAt ? 'NO_RECENT_POSITION' : 'NO_POSITION_YET';
    return {
      jobId: j.id, number: j.number, customer: j.customer.fullName, status: j.status,
      vehicle: j.vehicle && { id: j.vehicle.id, name: j.vehicle.name, registrationNumber: j.vehicle.registrationNumber },
      driver: j.assignments[0]?.employee.fullName ?? null,
      reason, stopReason: sess?.status === 'ENDED' ? sess.endReason : null,
      lastLocationAt: j.vehicle?.lastLocationAt ?? null,
      minutesSincePosition: j.vehicle?.lastLocationAt ? Math.round((now.getTime() - j.vehicle.lastLocationAt.getTime()) / 60000) : null,
    };
  });

  const operations = {
    generatedAt: dualDate(now),
    jobs: {
      scheduledToday: { count: scheduledToday, list: { scheduledFrom: todayIso(todayR.start), scheduledTo: todayIso(todayR.end), excludeCancelled: true } },
      waitingToStart: { count: buckets.SCHEDULED, list: { bucket: 'SCHEDULED' } },
      lateToStart: { count: lateToStart, list: { bucket: 'SCHEDULED', scheduledTo: todayIso(new Date(now.getTime() - 30 * 60_000)) } },
      inProgress: { count: buckets.IN_PROGRESS, list: { bucket: 'IN_PROGRESS' } },
      awaitingConfirmation: {
        count: buckets.AWAITING_CONFIRMATION,
        oldestWaitingMinutes: oldestWaiting?.completedAt ? Math.round((now.getTime() - oldestWaiting.completedAt.getTime()) / 60000) : null,
        list: { bucket: 'AWAITING_CONFIRMATION' },
      },
      missingMapPins: { count: missingPins[0]?.n ?? 0, list: { missingPins: true } },
    },
    upcomingBookings: {
      count: upcoming,
      next: nextAppt && { id: nextAppt.id, number: nextAppt.number, customer: nextAppt.customer.fullName, at: dualDate(nextAppt.scheduledStart) },
    },
    completedMoves: {
      thisMonth: { count: completedMonth, list: { bucket: 'COMPLETED', completedFrom: todayIso(monthR.start), completedTo: todayIso(monthR.end) } },
      today: { count: completedToday, list: { bucket: 'COMPLETED', completedFrom: todayIso(todayR.start), completedTo: todayIso(todayR.end) } },
      yesterday: { count: completedYesterday, list: { bucket: 'COMPLETED', completedFrom: todayIso(yestR.start), completedTo: todayIso(yestR.end) } },
    },
    gps: {
      vehiclesLive: await prisma.vehicle.count({ where: { isActive: true, lastLocationAt: { gte: liveSince } } }),
      inProgressWithoutGps: withoutGps, // honest: jobs running but no fresh position from phone or tracker
      withoutGpsJobs: gpsProblems, // Fix 11: one row per job with the reason
    },
  };

  if (!can(user, P.DASHBOARD_FINANCE)) return { role: user.role, operations };

  const ymd = `${today.year}-${String(today.month).padStart(2, '0')}-${String(today.day).padStart(2, '0')}`;
  const [dailyExp, pnl, pendingExpenses, receivables] = await Promise.all([
    prisma.$queryRaw<{ kind: string; category_code: string; total: string }[]>`
      SELECT kind::text, category_code, SUM(amount)::text AS total FROM v_expenses_effective
      WHERE scope = 'DAILY' AND expense_date = ${ymd}::date GROUP BY 1, 2`,
    profitAndLoss(monthR),
    prisma.expense.count({ where: { status: 'PENDING' } }),
    prisma.$queryRaw<{ total: string; count: number }[]>`SELECT COALESCE(SUM(outstanding),0)::text AS total, COUNT(*)::int AS count FROM v_ar_aging`,
  ]);
  return {
    role: user.role,
    operations,
    finance: {
      dailyExpenses: { total: toMoneyString(sum(dailyExp.map((r) => r.total))), breakdown: dailyExp },
      monthlyExpenses: { total: toMoneyString(money(pnl.monthlyExpenses).plus(money(pnl.salaries))), monthly: pnl.monthlyExpenses, salaries: pnl.salaries, byCategory: pnl.expenseByCategory },
      profitLoss: { revenue: pnl.grossRevenue, cashReceived: pnl.paymentsReceived, totalExpenses: pnl.totalExpenses, netProfit: pnl.netProfit, isLoss: pnl.isLoss, marginPct: pnl.netMarginPct },
      expensesPendingApproval: pendingExpenses,
      receivables: receivables[0],
    },
  };
}
