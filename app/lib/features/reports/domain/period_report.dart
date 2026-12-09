import '../../../core/calendar/ethiopian_date.dart';
import '../../../core/money/money.dart';

/// Fix 04 — the filter the owner touches: Day / Week / Month / Year.
enum Granularity { day, week, month, year }

extension GranularityX on Granularity {
  String toApi() => name.toUpperCase();
  String label() => switch (this) { Granularity.day => 'Day', Granularity.week => 'Week', Granularity.month => 'Month', Granularity.year => 'Year' };
  String previousLabel() => switch (this) { Granularity.day => 'yesterday', Granularity.week => 'last week', Granularity.month => 'last month', Granularity.year => 'last year' };
}

enum ReportKind { income, expense }

enum ReportCalendar { ethiopian, gregorian }

/// Moves the anchor date by [n] periods. The server decides the exact period boundaries for any date
/// inside it; the app only needs a date that lands in the neighbouring period.
DateTime shiftAnchor(DateTime anchor, Granularity g, ReportCalendar cal, int n) {
  final a = DateTime.utc(anchor.year, anchor.month, anchor.day);
  switch (g) {
    case Granularity.day:
      return a.add(Duration(days: n));
    case Granularity.week:
      return a.add(Duration(days: 7 * n));
    case Granularity.month:
      if (cal == ReportCalendar.gregorian) return DateTime.utc(a.year, a.month + n, 1);
      var e = EthiopianDate.fromGregorian(a);
      var y = e.year, m = e.month;
      for (var i = 0; i < n.abs(); i++) {
        if (n > 0) {
          (y, m) = m == 13 ? (y + 1, 1) : (y, m + 1);
        } else {
          (y, m) = m == 1 ? (y - 1, 13) : (y, m - 1);
        }
      }
      e = EthiopianDate(y, m, 1);
      return e.toGregorian();
    case Granularity.year:
      if (cal == ReportCalendar.gregorian) return DateTime.utc(a.year + n, 1, 1);
      return EthiopianDate(EthiopianDate.fromGregorian(a).year + n, 1, 1).toGregorian();
  }
}

String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class CategoryTotal {
  const CategoryTotal({required this.code, required this.label, required this.total, required this.count, required this.share});
  final String code, label;
  final Money total;
  final int count;
  final double share; // percent
}

class SeriesPoint {
  const SeriesPoint({required this.key, required this.short, required this.start, required this.income, required this.expense, required this.selected});
  final String key, short;
  final DateTime start;
  final Money income, expense;
  final bool selected;
}

class PeriodReport {
  const PeriodReport({required this.label, required this.total, required this.count, required this.changePct, required this.previousTotal, required this.byCategory, required this.series});
  final String label;
  final Money total, previousTotal;
  final int count;
  final String? changePct;
  final List<CategoryTotal> byCategory;
  final List<SeriesPoint> series;

  factory PeriodReport.fromJson(Map<String, dynamic> j, {String locale = 'en'}) => PeriodReport(
        label: ((j['period'] as Map)['label'] as Map)[locale] as String,
        total: Money.parse(j['total'] as String),
        previousTotal: Money.parse((j['previous'] as Map)['total'] as String),
        count: j['count'] as int,
        changePct: j['changePct'] as String?,
        byCategory: (j['byCategory'] as List).cast<Map<String, dynamic>>().map((c) => CategoryTotal(code: c['code'] as String, label: c['label'] as String, total: Money.parse(c['total'] as String), count: c['count'] as int, share: (c['share'] as num).toDouble())).toList(),
        series: (j['series'] as List).cast<Map<String, dynamic>>().map((s) => SeriesPoint(
              key: s['key'] as String, short: (s['short'] as Map)[locale] as String, start: DateTime.parse('${s['start']}T00:00:00Z'),
              income: Money.parse(s['income'] as String), expense: Money.parse(s['expense'] as String), selected: s['selected'] as bool,
            )).toList(),
      );
}

class ReportQuery {
  const ReportQuery({required this.granularity, required this.anchor, required this.kind, required this.calendar});
  final Granularity granularity;
  final DateTime anchor;
  final ReportKind kind;
  final ReportCalendar calendar;

  ReportQuery copyWith({Granularity? granularity, DateTime? anchor, ReportKind? kind, ReportCalendar? calendar}) =>
      ReportQuery(granularity: granularity ?? this.granularity, anchor: anchor ?? this.anchor, kind: kind ?? this.kind, calendar: calendar ?? this.calendar);

  Map<String, String> toApi() => {'granularity': granularity.toApi(), 'date': ymd(anchor), 'kind': kind.name.toUpperCase(), 'calendar': calendar.name.toUpperCase()};

  @override
  bool operator ==(Object other) => other is ReportQuery && other.granularity == granularity && other.anchor == anchor && other.kind == kind && other.calendar == calendar;
  @override
  int get hashCode => Object.hash(granularity, anchor, kind, calendar);
}

abstract interface class PeriodReportRepository {
  Future<PeriodReport> load(ReportQuery q, {String locale = 'en'});
}
