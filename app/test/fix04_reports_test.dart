import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/money/money.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/reports/domain/period_report.dart';
import 'package:moving_ops/features/reports/presentation/reports_screen.dart';

final today = DateTime.utc(2026, 11, 22);

class FakeReports implements PeriodReportRepository {
  final calls = <ReportQuery>[];
  @override
  Future<PeriodReport> load(ReportQuery q, {String locale = 'en'}) async {
    calls.add(q);
    final n = switch (q.granularity) { Granularity.day => 14, Granularity.week => 12, Granularity.month => 12, Granularity.year => 5 };
    return PeriodReport(
      label: '${q.granularity.label()} of ${ymd(q.anchor)}',
      total: Money.parse('3000'), previousTotal: Money.parse('1500'), count: 2, changePct: '100.0',
      byCategory: [CategoryTotal(code: 'LOCAL_MOVE', label: 'Local move', total: Money.parse('3000'), count: 2, share: 100)],
      series: [for (var i = 0; i < n; i++) SeriesPoint(key: 'k$i', short: '$i', start: q.anchor.subtract(Duration(days: (n - 1 - i) * 7)), income: Money.parse('${i * 100}'), expense: Money.parse('50'), selected: i == n - 1)],
    );
  }
}

Widget host(FakeReports repo, {MediaQueryData? mq}) {
  Widget screen = ReportsScreen(today: today);
  if (mq != null) screen = MediaQuery(data: mq, child: screen);
  return ProviderScope(overrides: [periodReportRepositoryProvider.overrideWithValue(repo)], child: MaterialApp(theme: buildTheme(), home: screen));
}

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 2376);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
}

void main() {
  group('period navigation (pure)', () {
    test('day / week move by 1 and 7 days', () {
      expect(shiftAnchor(today, Granularity.day, ReportCalendar.gregorian, -1), DateTime.utc(2026, 11, 21));
      expect(shiftAnchor(today, Granularity.week, ReportCalendar.gregorian, 1), DateTime.utc(2026, 11, 29));
    });
    test('Gregorian month: Jan 31 + 1 month lands in February (not March)', () {
      expect(shiftAnchor(DateTime.utc(2027, 1, 31), Granularity.month, ReportCalendar.gregorian, 1), DateTime.utc(2027, 2, 1));
      expect(shiftAnchor(DateTime.utc(2027, 1, 15), Granularity.month, ReportCalendar.gregorian, -1), DateTime.utc(2026, 12, 1));
    });
    test('Ethiopian month: Hidar → Tahsas, Nehase → Pagume → Meskerem', () {
      expect(shiftAnchor(today, Granularity.month, ReportCalendar.ethiopian, 1), DateTime.utc(2026, 12, 10)); // Tahsas 1, 2019
      expect(shiftAnchor(DateTime.utc(2027, 8, 20), Granularity.month, ReportCalendar.ethiopian, 1), DateTime.utc(2027, 9, 6)); // Pagume 1, 2019
      expect(shiftAnchor(DateTime.utc(2027, 9, 6), Granularity.month, ReportCalendar.ethiopian, 1), DateTime.utc(2027, 9, 12)); // Meskerem 1, 2020
    });
    test('years', () {
      expect(shiftAnchor(today, Granularity.year, ReportCalendar.gregorian, -1), DateTime.utc(2025, 1, 1));
      expect(shiftAnchor(today, Granularity.year, ReportCalendar.ethiopian, 1), DateTime.utc(2027, 9, 12)); // Meskerem 1, 2020
    });
  });

  group('reports screen', () {
    testWidgets('touching Week / Day re-queries the same date with the new period size', (t) async {
      phone(t);
      final repo = FakeReports();
      await t.pumpWidget(host(repo));
      await t.pumpAndSettle();
      expect(repo.calls.last.granularity, Granularity.month);
      await t.tap(find.text('Week'));
      await t.pumpAndSettle();
      expect(repo.calls.last.granularity, Granularity.week);
      expect(repo.calls.last.anchor, today);
      expect(find.text('Week of 2026-11-22'), findsOneWidget);
      expect(find.text('Last 12 weeks'), findsOneWidget);
      await t.tap(find.text('Day'));
      await t.pumpAndSettle();
      expect(find.text('Last 14 days'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key! as ValueKey).value}'.startsWith('bar-')), findsNWidgets(14));
    });

    testWidgets('arrows move by one period of the chosen size', (t) async {
      phone(t);
      final repo = FakeReports();
      await t.pumpWidget(host(repo));
      await t.pumpAndSettle();
      await t.tap(find.text('Week'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('prev-period')));
      await t.pumpAndSettle();
      expect(repo.calls.last.anchor, DateTime.utc(2026, 11, 15));
      await t.tap(find.text('Day'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('next-period')));
      await t.pumpAndSettle();
      expect(repo.calls.last.anchor, DateTime.utc(2026, 11, 16));
    });

    testWidgets('tapping a bar opens that period; change vs previous is shown', (t) async {
      phone(t);
      final repo = FakeReports();
      await t.pumpWidget(host(repo));
      await t.pumpAndSettle();
      expect(find.textContaining('100.0% vs last month'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('bar-k0')));
      await t.tap(find.byKey(const Key('bar-k0')));
      await t.pumpAndSettle();
      expect(repo.calls.last.anchor, today.subtract(const Duration(days: 11 * 7)));
    });

    testWidgets('income/expense toggle keeps the period', (t) async {
      phone(t);
      final repo = FakeReports();
      await t.pumpWidget(host(repo));
      await t.pumpAndSettle();
      await t.tap(find.text('Week'));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(SegmentedButton<ReportKind>), matching: find.text('Expense')));
      await t.pumpAndSettle();
      expect(repo.calls.last.kind, ReportKind.expense);
      expect(repo.calls.last.granularity, Granularity.week);
      expect(find.text('Expenses by category'), findsOneWidget);
    });

    testWidgets('no overflow on a small phone with 1.6× text', (t) async {
      t.view.physicalSize = const Size(720, 1520);
      t.view.devicePixelRatio = 2.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(FakeReports(), mq: const MediaQueryData(size: Size(360, 760), textScaler: TextScaler.linear(1.6))));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  });
}
