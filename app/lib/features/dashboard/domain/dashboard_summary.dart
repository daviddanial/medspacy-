import '../../../core/money/money.dart';

/// A number on the dashboard + the exact filter that opens its list (Fix 01: card == list).
class Counter {
  const Counter(this.count, [this.listQuery = const {}]);
  final int count;
  final Map<String, String> listQuery;
}

class NextAppointment {
  const NextAppointment({required this.number, required this.customer, required this.at});
  final String number;
  final String customer;
  final DateTime at;
}

class OperationsSummary {
  const OperationsSummary({
    required this.scheduledToday, required this.waitingToStart, required this.lateToStart, required this.inProgress,
    required this.awaitingConfirmation, required this.missingMapPins, required this.upcomingBookings, required this.next,
    required this.completedThisMonth, required this.completedToday, required this.completedYesterday,
    required this.vehiclesLive, required this.inProgressWithoutGps, this.oldestWaitingMinutes,
  });

  final Counter scheduledToday, waitingToStart, lateToStart, inProgress, awaitingConfirmation, missingMapPins;
  final int upcomingBookings;
  final NextAppointment? next;
  final Counter completedThisMonth, completedToday, completedYesterday;
  final int vehiclesLive, inProgressWithoutGps;
  final int? oldestWaitingMinutes;
}

/// Present ONLY for users with dashboard.finance.read (admin by default). The server omits it otherwise.
class FinanceSummary {
  const FinanceSummary({required this.dailyExpenses, required this.monthlyExpenses, required this.salaries, required this.revenue, required this.cashReceived, required this.totalExpenses, required this.netProfit, required this.isLoss, required this.expensesPendingApproval, required this.receivablesTotal});
  final Money dailyExpenses, monthlyExpenses, salaries, revenue, cashReceived, totalExpenses, netProfit, receivablesTotal;
  final bool isLoss;
  final int expensesPendingApproval;
}

class DashboardSummary {
  const DashboardSummary({required this.operations, this.finance});
  final OperationsSummary operations;
  final FinanceSummary? finance;
}

abstract interface class DashboardRepository {
  Future<DashboardSummary> load();
}
