import { prisma } from '../../lib/prisma.js';
import { addDays, addisDayRange, addisMonthRange, addisToday, dualDate } from '../../lib/business-time.js';
import { profitAndLoss } from '../reports/reports.service.js';
import { getSetting } from '../settings/settings.service.js';
import { money, sum, toMoneyString } from '../../lib/money.js';

/**
 * Admin dashboard: every number is computed from live rows. No cached/hardcoded figures.
 * One round-trip for the 5 cards + operational strip.
 */
export async function adminDashboard(now = new Date()) {
  const today = addisToday(now);
  const todayR = addisDayRange(today);
  const yestR = addisDayRange(addDays(today, -1));
  const monthR = addisMonthRange(today.year, today.month);
  const liveThreshold = await getSetting<number>('gps.live_threshold_seconds', 120);

  const [upcomingCount, todayScheduled, nextAppt, completedMonth, completedToday, completedYesterday, dailyExp, pnl, activeVehicles, liveVehicles, pendingApprovals, overdueBalance] =
    await Promise.all([
      prisma.appointment.count({ where: { status: { in: ['PENDING', 'CONFIRMED', 'RESCHEDULED'] }, scheduledStart: { gte: now }, deletedAt: null } }),
      prisma.movingJob.count({ where: { scheduledStart: { gte: todayR.start, lt: todayR.end }, status: { notIn: ['CANCELLED'] }, deletedAt: null } }),
      prisma.appointment.findFirst({ where: { status: { in: ['PENDING', 'CONFIRMED', 'RESCHEDULED'] }, scheduledStart: { gte: now }, deletedAt: null }, orderBy: { scheduledStart: 'asc' }, include: { customer: { select: { fullName: true } } } }),
      prisma.movingJob.count({ where: { status: 'COMPLETED', completedAt: { gte: monthR.start, lt: monthR.end } } }),
      prisma.movingJob.count({ where: { status: 'COMPLETED', completedAt: { gte: todayR.start, lt: todayR.end } } }),
      prisma.movingJob.count({ where: { status: 'COMPLETED', completedAt: { gte: yestR.start, lt: yestR.end } } }),
      prisma.$queryRaw<{ kind: string; category_code: string; total: string }[]>`
        SELECT kind::text, category_code, SUM(amount)::text AS total FROM v_expenses_effective
        WHERE scope = 'DAILY' AND expense_date = ${`${today.year}-${String(today.month).padStart(2, '0')}-${String(today.day).padStart(2, '0')}`}::date
        GROUP BY 1, 2`,
      profitAndLoss(monthR),
      prisma.movingJob.count({ where: { status: { in: ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING'] } } }),
      prisma.vehicle.count({ where: { lastLocationAt: { gte: new Date(now.getTime() - liveThreshold * 1000) }, isActive: true } }),
      prisma.expense.count({ where: { status: 'PENDING' } }),
      prisma.$queryRaw<{ total: string; count: number }[]>`SELECT COALESCE(SUM(outstanding),0)::text AS total, COUNT(*)::int AS count FROM v_ar_aging`,
    ]);

  return {
    generatedAt: dualDate(now),
    cards: {
      upcomingBookings: {
        upcoming: upcomingCount,
        scheduledToday: todayScheduled,
        next: nextAppt && { id: nextAppt.id, number: nextAppt.number, customer: nextAppt.customer.fullName, at: dualDate(nextAppt.scheduledStart) },
      },
      completedMoves: { thisMonth: completedMonth, today: completedToday, yesterday: completedYesterday },
      dailyExpenses: { total: toMoneyString(sum(dailyExp.map((r) => r.total))), breakdown: dailyExp },
      monthlyExpenses: { total: toMoneyString(money(pnl.monthlyExpenses).plus(money(pnl.salaries))), monthly: pnl.monthlyExpenses, salaries: pnl.salaries, byCategory: pnl.expenseByCategory },
      profitLoss: {
        revenue: pnl.grossRevenue, cashReceived: pnl.paymentsReceived, totalExpenses: pnl.totalExpenses,
        netProfit: pnl.netProfit, isLoss: pnl.isLoss, marginPct: pnl.netMarginPct,
      },
    },
    operations: { jobsInProgress: activeVehicles, vehiclesLive: liveVehicles, expensesPendingApproval: pendingApprovals, receivables: overdueBalance[0] },
  };
}
