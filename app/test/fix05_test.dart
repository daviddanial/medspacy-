import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/api/api_exception.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/money/money.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/core/widgets/friendly_error.dart';
import 'package:moving_ops/features/appointments/domain/booking.dart';
import 'package:moving_ops/features/appointments/presentation/new_booking_screen.dart';
import 'package:moving_ops/features/booking_calendar/domain/availability.dart';
import 'package:moving_ops/features/ledger/data/rest_ledger_repository.dart';
import 'package:moving_ops/features/locations/domain/picked_location.dart';
import 'package:moving_ops/features/ledger/domain/ledger.dart';
import 'package:moving_ops/features/reports/domain/period_report.dart';
import 'package:moving_ops/features/reports/domain/profit_loss.dart';
import 'package:moving_ops/features/reports/presentation/profit_loss_screen.dart';
import 'package:moving_ops/features/task_logs/domain/task_log.dart';
import 'package:moving_ops/features/task_logs/presentation/crew_task_bar.dart';

final today = DateTime.utc(2026, 11, 22);

DioException dio404(Object? body, [String path = '/ledger/month']) {
  final ro = RequestOptions(path: path);
  return DioException(requestOptions: ro, type: DioExceptionType.badResponse, response: Response(requestOptions: ro, statusCode: 404, data: body));
}

// ------------------------------------------------------------------------------------------ P&L
Map<String, dynamic> pnlJson(String g, String date) => {
      'period': {'key': '$g-$date', 'label': {'en': g == 'DAY' ? 'Sun 22 Nov 2026' : 'November 2026', 'am': '…'}},
      'statement': {
        'recognisedRevenue': '20000.00', 'cashReceived': '5000.00', 'outstanding': '15000.00', 'dailyExpenses': '1250.00',
        'monthlyExpenses': g == 'DAY' ? '500.00' : '15500.00', 'salaries': g == 'DAY' ? '222.00' : '6882.00',
        'totalExpenses': g == 'DAY' ? '1972.00' : '23632.00', 'netProfit': g == 'DAY' ? '18028.00' : '-3632.00', 'marginPct': g == 'DAY' ? '90.1' : '-18.2', 'isLoss': g != 'DAY',
      },
      'previous': {'label': {'en': 'October 2026'}, 'netProfit': '1000.00', 'recognisedRevenue': '9000.00'},
      'netChangePct': '-463.2', 'monthlyCostsSpread': g == 'DAY', 'policy': 'Revenue is recognised on completion.',
      'series': [
        for (var i = 0; i < 6; i++)
          {'key': 'k$i', 'short': {'en': 'M$i'}, 'label': {'en': 'Month $i'}, 'start': '2026-0${i + 4}-01', 'revenue': '100.00', 'expenses': '50.00', 'net': i.isEven ? '50.00' : '-20.00', 'selected': i == 5},
      ],
    };

class FakePnl implements ProfitLossRepository {
  final asked = <PnlQuery>[];
  Object? fail;
  @override
  Future<ProfitLoss> load(PnlQuery q, {String locale = 'en'}) async {
    asked.add(q);
    if (fail != null) throw fail!;
    return ProfitLoss.fromJson(pnlJson(q.granularity.toApi(), ymd(q.anchor)), locale: locale);
  }
}

Widget pnlHost(FakePnl repo, {MediaQueryData? mq}) {
  Widget screen = ProfitLossScreen(today: today);
  if (mq != null) screen = MediaQuery(data: mq, child: screen);
  return ProviderScope(overrides: [profitLossRepositoryProvider.overrideWithValue(repo)], child: MaterialApp(theme: buildTheme(), home: screen));
}

// ------------------------------------------------------------------------------------- booking
class FakeAvail implements AvailabilityRepository {
  @override
  Future<Map<DateTime, DayHeat>> month(MonthKey m) async => {};
  @override
  Future<DayBoard> day(DateTime date) async => DayBoard(date: date, vehicles: const [
        VehicleDay(vehicleId: 'v1', registration: 'AA-3-12345', name: 'Isuzu FSR 1', morning: FreeSlot(), afternoon: BookedSlot(appointmentId: 'a', number: 'APT-000009', customer: 'Almaz', status: 'CONFIRMED')),
        VehicleDay(vehicleId: 'v2', registration: 'AA-3-12346', name: 'Isuzu NPR 2', morning: FreeSlot(), afternoon: FreeSlot()),
      ]);
  @override
  Future<void> confirmAppointment(String appointmentId) async {}
  @override
  Future<void> assignTruck(String appointmentId, String vehicleId) async {}
}

class FakeBooking implements BookingRepository {
  @override
  Future<List<CustomerLite>> searchCustomers(String query) async => [const CustomerLite(id: 'c1', name: 'Flow Test Customer', phone: '+251911223344', code: 'CUS-1')];
  @override
  Future<CustomerLite> createCustomer({required String name, required String phone, required CustomerType type}) async => CustomerLite(id: 'c2', name: name, phone: phone);
  @override
  Future<CreatedBooking> create(BookingDraft draft) async => const CreatedBooking(id: 'x', number: 'APT-000100');
}

Widget bookingHost({MediaQueryData? mq, Size? size}) {
  Widget screen = NewBookingScreen(initialDate: today, today: today);
  if (mq != null) screen = MediaQuery(data: mq, child: screen);
  return ProviderScope(
    overrides: [availabilityRepositoryProvider.overrideWithValue(FakeAvail()), bookingRepositoryProvider.overrideWithValue(FakeBooking())],
    child: MaterialApp(theme: buildTheme(), home: screen),
  );
}

// ---------------------------------------------------------------------------------- task logs
class FakeTasks implements TaskLogRepository {
  final ops = <Map<String, Object?>>[];
  @override
  Future<List<TaskLog>> mine(String jobId, String employeeId) async => const [];
  @override
  Future<String> start(String jobId, CrewTask task, {DateTime? startedAt}) async {
    ops.add({'action': 'start', 'task': task.toApi(), 'startedAt': startedAt});
    return 'op-${ops.length}';
  }
  @override
  Future<void> finish(String jobId, TaskLog log, {DateTime? endedAt}) async => ops.add({'action': 'finish', 'logId': log.serverId, 'startOperationId': log.startOperationId});
}

void main() {
  group('C — no raw exceptions ("Instance of FIa", "DioException … 404")', () {
    test('a failure prints its message', () {
      expect('${const ForbiddenFailure()}', 'You do not have permission to do this.');
      expect('${const NetworkFailure()}', isNot(contains('Instance of')));
    });
    test('404 of a missing endpoint = server needs the update; 404 of a record = not found', () {
      expect(mapDioError(dio404('<html>Cannot GET /api/v1/ledger/month</html>')), isA<ServerUpdateNeededFailure>());
      expect(mapDioError(dio404({'error': {'code': 'ROUTE_NOT_FOUND', 'message': 'No API endpoint'}})), isA<ServerUpdateNeededFailure>());
      final nf = mapDioError(dio404({'error': {'code': 'NOT_FOUND', 'message': 'Job not found'}}));
      expect(nf, isA<NotFoundFailure>());
      expect(nf.message, 'Job not found');
    });
    testWidgets('FriendlyError never shows internals', (t) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: FriendlyError(StateError('Instance of FIa: boom'), onRetry: () {}))));
      expect(find.textContaining('Instance of'), findsNothing);
      expect(find.text('Something went wrong. Please try again.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
    test('ledger JSON from the v1.7 server', () {
      final m = ledgerMonthFromJson({'cashIn': '7500.00', 'cashOut': '1200.00', 'net': '6300.00', 'incomeCount': 2, 'expenseCount': 1});
      expect(m.net.toApi(), '6300.00');
      final e = ledgerEntryFromJson({'id': '1', 'kind': 'expense', 'title': 'Fuel', 'date': '2026-11-21', 'amount': '300.00', 'jobNumber': null, 'type': null, 'method': 'CASH', 'note': 'awaiting approval', 'finalized': false});
      expect(e.kind, LedgerKind.expense);
      expect(e.finalized, isFalse);
    });
  });

  group('B — detailed Profit & Loss with the date filter', () {
    testWidgets('shows the detailed statement; Day re-asks the server for that day; spread note', (t) async {
      final repo = FakePnl();
      await t.pumpWidget(pnlHost(repo));
      await t.pumpAndSettle();
      expect(repo.asked.last.granularity, Granularity.month);
      for (final s in ['Revenue (completed jobs)', 'Cash received', 'Still to collect', 'Daily expenses', 'Monthly expenses', 'Salaries', 'Total expenses']) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(find.text('-3,632.00 ETB'), findsWidgets);
      expect(find.text('Margin -18.2%'), findsOneWidget);
      await t.tap(find.text('Day'));
      await t.pumpAndSettle();
      expect(repo.asked.last.granularity, Granularity.day);
      expect(ymd(repo.asked.last.anchor), '2026-11-22');
      expect(find.text('Monthly expenses *'), findsOneWidget);
      expect(find.byKey(const Key('pnl-spread-note')), findsOneWidget);
      await t.tap(find.byKey(const Key('pnl-prev')));
      await t.pumpAndSettle();
      expect(ymd(repo.asked.last.anchor), '2026-11-21');
    });
    testWidgets('old server → a sentence, not "Instance of FIa"', (t) async {
      final repo = FakePnl()..fail = const ServerUpdateNeededFailure('/reports/profit-loss-period');
      await t.pumpWidget(pnlHost(repo));
      await t.pumpAndSettle();
      expect(find.textContaining('latest server update'), findsOneWidget);
      expect(find.textContaining('Instance of'), findsNothing);
    });
    testWidgets('360 dp, text 1.6× — no overflow', (t) async {
      t.view.physicalSize = const Size(720, 1520);
      t.view.devicePixelRatio = 2.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(pnlHost(FakePnl(), mq: const MediaQueryData(size: Size(360, 760), textScaler: TextScaler.linear(1.6))));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  });

  group('A — full-screen New booking', () {
    test('phone numbers are cleaned like the server does', () {
      expect(normalizeEthiopianPhone('0911 22 33 44'), '+251911223344');
      expect(normalizeEthiopianPhone('+251-911-223344'), '+251911223344');
      expect(normalizeEthiopianPhone('911223344'), '+251911223344');
      expect(normalizeEthiopianPhone('0711223344'), '+251711223344');
      expect(normalizeEthiopianPhone('0111223344'), isNull);
      expect(normalizeEthiopianPhone('12345'), isNull);
    });
    test('the booking is sent as a truck slot', () {
      const p = PickedLocation(addressText: 'Bole, near Edna Mall', lat: 8.9957, lng: 38.7896, source: PinSource.mapPin);
      final d = BookingDraft(customerId: 'c', date: today, slot: SlotChoice.fullDay, days: 2, vehicleId: 'v2', pickup: p, destination: p, price: Money.parse('15000'));
      final j = d.toApi();
      expect(j['slot'], {'vehicleId': 'v2', 'date': '2026-11-22', 'parts': ['MORNING', 'AFTERNOON'], 'days': 2});
      expect(j['estimatedPrice'], '15000.00');
      expect(j.containsKey('when'), isFalse);
    });
    testWidgets('trucks follow the half-day; empty form says what is missing', (t) async {
      t.view.physicalSize = const Size(1080, 2376);
      t.view.devicePixelRatio = 2.7;
      addTearDown(t.view.reset);
      await t.pumpWidget(bookingHost());
      await t.pumpAndSettle();
      expect(find.text('2 of 2 trucks free · Morning 07:00–12:30'), findsOneWidget);
      await t.tap(find.byKey(const Key('slot-fullDay')));
      await t.pumpAndSettle();
      expect(find.textContaining('1 of 2 trucks free'), findsOneWidget);
      expect(find.textContaining('Afternoon: APT-000009'), findsOneWidget);
      await t.tap(find.byKey(const Key('create-booking')));
      await t.pumpAndSettle();
      expect(find.text('Choose a customer or add a new one'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Choose a free truck'), 200, scrollable: find.descendant(of: find.byKey(const Key('booking-form')), matching: find.byType(Scrollable)).first);
      expect(find.text('Choose a free truck'), findsOneWidget);
    });
    testWidgets('searching selects a customer', (t) async {
      t.view.physicalSize = const Size(1080, 2376);
      t.view.devicePixelRatio = 2.7;
      addTearDown(t.view.reset);
      await t.pumpWidget(bookingHost());
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('customer-search')), 'Flow');
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      await t.tap(find.text('Flow Test Customer'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('chosen-customer')), findsOneWidget);
    });
    for (final (name, size) in [('360 dp phone', const Size(360, 760)), ('tablet two columns', const Size(900, 700))]) {
      testWidgets('$name, text 1.6× — no overflow, date on one line', (t) async {
        t.view.physicalSize = size * 2;
        t.view.devicePixelRatio = 2.0;
        addTearDown(t.view.reset);
        await t.pumpWidget(bookingHost(mq: MediaQueryData(size: size, textScaler: const TextScaler.linear(1.6))));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final date = t.widget<Text>(find.byKey(const Key('booking-date-text')));
        expect(date.maxLines, 1);
        expect(date.data, contains('Sun 22 Nov 2026'));
        await t.tap(find.byKey(const Key('new-customer')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });

  group('D — optional crew task times', () {
    test('durations and time checks', () {
      expect(formatDuration(const Duration(minutes: 45)), '45 min');
      expect(formatDuration(const Duration(minutes: 90)), '1 h 30 min');
      expect(formatDuration(const Duration(hours: 2)), '2 h');
      final now = DateTime(2026, 11, 22, 10);
      expect(taskTimeProblem(start: DateTime(2026, 11, 22, 9), now: now), isNull);
      expect(taskTimeProblem(start: DateTime(2026, 11, 22, 11), now: now), contains('future'));
      expect(taskTimeProblem(start: DateTime(2026, 11, 22, 9), end: DateTime(2026, 11, 22, 8), now: now), contains('before'));
    });
    test('start now / picked time, no double start, finish refers to the start operation (offline)', () async {
      final repo = FakeTasks();
      final now = DateTime(2026, 11, 22, 10);
      final c = TaskLogsController(repo, 'job', 'emp', clock: () => now);
      await Future<void>.delayed(Duration.zero);
      expect(await c.start(CrewTask.packing), isNull);
      expect(await c.start(CrewTask.packing), contains('already running'));
      expect(await c.start(CrewTask.loading, startedAt: DateTime(2026, 11, 22, 9, 10)), isNull);
      expect(c.state.where((l) => l.isOpen).length, 2);
      expect(c.state.last.manual, isTrue);
      expect(await c.finish(c.state.first), isNull);
      expect(repo.ops.last, {'action': 'finish', 'logId': null, 'startOperationId': 'op-1'});
      expect(c.state.first.isOpen, isFalse);
    });
    testWidgets('collapsed by default and says it is optional', (t) async {
      await t.pumpWidget(ProviderScope(
        overrides: [taskLogRepositoryProvider.overrideWithValue(FakeTasks())],
        child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: CrewTaskBar(jobId: 'j', employeeId: 'e'))),
      ));
      await t.pumpAndSettle();
      expect(find.text('Task times (optional)'), findsOneWidget);
      expect(find.byKey(const Key('start-packing')), findsNothing);
      await t.tap(find.text('Task times (optional)'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('start-packing')), findsOneWidget);
      expect(find.text('Optional — the job can be finished without it.'), findsOneWidget);
    });
  });
}
