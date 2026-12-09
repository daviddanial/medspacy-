import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/money/money.dart';
import '../domain/dashboard_summary.dart';

class RestDashboardRepository implements DashboardRepository {
  RestDashboardRepository(this._dio);
  final Dio _dio;

  @override
  Future<DashboardSummary> load() async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/dashboard');
      return fromJson(r.data!);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  static Counter _counter(Object? o) {
    final m = (o as Map).cast<String, dynamic>();
    final list = (m['list'] as Map?)?.map((k, v) => MapEntry(k as String, '$v')) ?? const <String, String>{};
    return Counter(m['count'] as int, list);
  }

  /// Visible for tests.
  static DashboardSummary fromJson(Map<String, dynamic> d) {
    final ops = (d['operations'] as Map).cast<String, dynamic>();
    final jobs = (ops['jobs'] as Map).cast<String, dynamic>();
    final up = (ops['upcomingBookings'] as Map).cast<String, dynamic>();
    final done = (ops['completedMoves'] as Map).cast<String, dynamic>();
    final gps = (ops['gps'] as Map).cast<String, dynamic>();
    final next = (up['next'] as Map?)?.cast<String, dynamic>();
    final operations = OperationsSummary(
      scheduledToday: _counter(jobs['scheduledToday']),
      waitingToStart: _counter(jobs['waitingToStart']),
      lateToStart: _counter(jobs['lateToStart']),
      inProgress: _counter(jobs['inProgress']),
      awaitingConfirmation: _counter(jobs['awaitingConfirmation']),
      oldestWaitingMinutes: (jobs['awaitingConfirmation'] as Map)['oldestWaitingMinutes'] as int?,
      missingMapPins: _counter(jobs['missingMapPins']),
      upcomingBookings: up['count'] as int,
      next: next == null ? null : NextAppointment(number: next['number'] as String, customer: next['customer'] as String, at: DateTime.parse((next['at'] as Map)['utc'] as String)),
      completedThisMonth: _counter(done['thisMonth']),
      completedToday: _counter(done['today']),
      completedYesterday: _counter(done['yesterday']),
      vehiclesLive: gps['vehiclesLive'] as int,
      inProgressWithoutGps: gps['inProgressWithoutGps'] as int,
      withoutGpsJobs: [
        for (final m in ((gps['withoutGpsJobs'] as List?) ?? const []).cast<Map<String, dynamic>>())
          GpsProblem(
            jobId: m['jobId'] as String, number: m['number'] as String, customer: (m['customer'] as String?) ?? '', reason: m['reason'] as String,
            driver: m['driver'] as String?, stopReason: m['stopReason'] as String?, minutesSincePosition: m['minutesSincePosition'] as int?,
            vehicle: m['vehicle'] == null ? null : '${(m['vehicle'] as Map)['registrationNumber']} · ${(m['vehicle'] as Map)['name']}',
          ),
      ],
    );
    final f = (d['finance'] as Map?)?.cast<String, dynamic>();
    if (f == null) return DashboardSummary(operations: operations);
    final pl = (f['profitLoss'] as Map).cast<String, dynamic>();
    final mo = (f['monthlyExpenses'] as Map).cast<String, dynamic>();
    return DashboardSummary(
      operations: operations,
      finance: FinanceSummary(
        dailyExpenses: Money.parse((f['dailyExpenses'] as Map)['total'] as String),
        monthlyExpenses: Money.parse(mo['total'] as String),
        salaries: Money.parse(mo['salaries'] as String),
        revenue: Money.parse(pl['revenue'] as String),
        cashReceived: Money.parse(pl['cashReceived'] as String),
        totalExpenses: Money.parse(pl['totalExpenses'] as String),
        netProfit: Money.parse(pl['netProfit'] as String),
        isLoss: pl['isLoss'] as bool,
        expensesPendingApproval: f['expensesPendingApproval'] as int,
        receivablesTotal: Money.parse(((f['receivables'] as Map?)?['total'] as String?) ?? '0'),
      ),
    );
  }
}
