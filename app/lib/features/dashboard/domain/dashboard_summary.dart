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

/// Fix 11 — one running job without a live position, and WHY (server reason code).
class GpsProblem {
  const GpsProblem({required this.jobId, required this.number, required this.customer, required this.reason, this.driver, this.vehicle, this.stopReason, this.minutesSincePosition});
  final String jobId, number, customer;
  final String reason; // NO_TRUCK | NOT_SHARING | NO_POSITION_YET | STOPPED | NO_RECENT_POSITION
  final String? driver, vehicle, stopReason;
  final int? minutesSincePosition;

  /// Plain words for the office: what happened and what to do.
  String get explanation => switch (reason) {
        'NO_TRUCK' => 'No truck is chosen for this job, so no truck can show on the map. Choose the truck.',
        'NOT_SHARING' => "The driver's phone has not started sharing. Ask the driver to open My jobs and tap Share location.",
        'NO_POSITION_YET' => 'Sharing started but no position arrived yet. The phone may be offline or its GPS is off.',
        'STOPPED' => switch (stopReason) {
            'DRIVER_STOPPED' => 'The driver turned sharing off (for example when logging out). Ask the driver to tap Share location.',
            'NEW_JOB' => 'The driver is sharing for another job now.',
            _ => 'Sharing has stopped for this job.',
          },
        _ => 'Last position ${minutesSincePosition ?? '?'} min ago. The phone may be offline, its GPS off, or the battery saver closed the app.',
      };
}

class OperationsSummary {
  const OperationsSummary({
    required this.scheduledToday, required this.waitingToStart, required this.lateToStart, required this.inProgress,
    required this.awaitingConfirmation, required this.missingMapPins, required this.upcomingBookings, required this.next,
    required this.completedThisMonth, required this.completedToday, required this.completedYesterday,
    required this.vehiclesLive, required this.inProgressWithoutGps, this.oldestWaitingMinutes, this.withoutGpsJobs = const [],
  });

  final Counter scheduledToday, waitingToStart, lateToStart, inProgress, awaitingConfirmation, missingMapPins;
  final int upcomingBookings;
  final NextAppointment? next;
  final Counter completedThisMonth, completedToday, completedYesterday;
  final int vehiclesLive, inProgressWithoutGps;
  final List<GpsProblem> withoutGpsJobs; // Fix 11 (empty from an older server)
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
