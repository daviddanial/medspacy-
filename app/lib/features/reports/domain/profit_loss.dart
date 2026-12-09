import '../../../core/money/money.dart';
import 'period_report.dart';

/// Fix 05 — the detailed Profit & Loss statement (same lines as before) for ANY period:
/// Day / Week / Month / Year, Ethiopian or Gregorian. Server: GET /reports/profit-loss-period.
class PnlStatement {
  const PnlStatement({
    required this.recognisedRevenue, required this.cashReceived, required this.outstanding,
    required this.dailyExpenses, required this.monthlyExpenses, required this.salaries,
    required this.totalExpenses, required this.netProfit, required this.marginPct, required this.isLoss,
  });
  final Money recognisedRevenue, cashReceived, outstanding, dailyExpenses, monthlyExpenses, salaries, totalExpenses, netProfit;
  final String? marginPct; // "12.5" or null when there is no revenue
  final bool isLoss;

  factory PnlStatement.fromJson(Map<String, dynamic> j) => PnlStatement(
        recognisedRevenue: Money.parse(j['recognisedRevenue'] as String), cashReceived: Money.parse(j['cashReceived'] as String),
        outstanding: Money.parse(j['outstanding'] as String), dailyExpenses: Money.parse(j['dailyExpenses'] as String),
        monthlyExpenses: Money.parse(j['monthlyExpenses'] as String), salaries: Money.parse(j['salaries'] as String),
        totalExpenses: Money.parse(j['totalExpenses'] as String), netProfit: Money.parse(j['netProfit'] as String),
        marginPct: j['marginPct'] as String?, isLoss: j['isLoss'] as bool,
      );
}

class PnlBar {
  const PnlBar({required this.key, required this.short, required this.label, required this.start, required this.revenue, required this.expenses, required this.net, required this.selected});
  final String key, short, label;
  final DateTime start;
  final Money revenue, expenses, net;
  final bool selected;
}

class ProfitLoss {
  const ProfitLoss({
    required this.label, required this.statement, required this.previousLabel, required this.previousNet,
    required this.netChangePct, required this.monthlyCostsSpread, required this.policy, required this.series,
  });
  final String label;
  final PnlStatement statement;
  final String previousLabel;
  final Money previousNet;
  final String? netChangePct;
  final bool monthlyCostsSpread; // true → the * footnote: monthly costs/salaries were spread over the days
  final String policy;
  final List<PnlBar> series;

  factory ProfitLoss.fromJson(Map<String, dynamic> j, {String locale = 'en'}) {
    String loc(Object? v) => v is Map ? (v[locale] ?? v['en']) as String : v as String;
    final prev = (j['previous'] as Map).cast<String, dynamic>();
    return ProfitLoss(
      label: loc((j['period'] as Map)['label']),
      statement: PnlStatement.fromJson((j['statement'] as Map).cast<String, dynamic>()),
      previousLabel: loc(prev['label']),
      previousNet: Money.parse(prev['netProfit'] as String),
      netChangePct: j['netChangePct'] as String?,
      monthlyCostsSpread: j['monthlyCostsSpread'] as bool? ?? false,
      policy: j['policy'] as String? ?? '',
      series: (j['series'] as List).cast<Map<String, dynamic>>().map((s) => PnlBar(
            key: s['key'] as String, short: loc(s['short']), label: loc(s['label']), start: DateTime.parse('${s['start']}T00:00:00Z'),
            revenue: Money.parse(s['revenue'] as String), expenses: Money.parse(s['expenses'] as String), net: Money.parse(s['net'] as String),
            selected: s['selected'] as bool,
          )).toList(),
    );
  }
}

class PnlQuery {
  const PnlQuery({required this.granularity, required this.anchor, required this.calendar});
  final Granularity granularity;
  final DateTime anchor;
  final ReportCalendar calendar;

  PnlQuery copyWith({Granularity? granularity, DateTime? anchor, ReportCalendar? calendar}) =>
      PnlQuery(granularity: granularity ?? this.granularity, anchor: anchor ?? this.anchor, calendar: calendar ?? this.calendar);

  Map<String, String> toApi() => {'granularity': granularity.toApi(), 'date': ymd(anchor), 'calendar': calendar.name.toUpperCase()};

  @override
  bool operator ==(Object other) => other is PnlQuery && other.granularity == granularity && other.anchor == anchor && other.calendar == calendar;
  @override
  int get hashCode => Object.hash(granularity, anchor, calendar);
}

abstract interface class ProfitLossRepository {
  Future<ProfitLoss> load(PnlQuery q, {String locale = 'en'});
}
