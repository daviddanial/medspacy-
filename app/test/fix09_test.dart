import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/money/money.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/authentication/domain/session.dart';
import 'package:moving_ops/features/driver_home/presentation/driver_home_screen.dart';
import 'package:moving_ops/features/ledger/domain/ledger_forms.dart';
import 'package:moving_ops/features/ledger/presentation/driver_expense_screen.dart';
import 'package:moving_ops/features/ledger/presentation/receipt_photos.dart';
import 'package:moving_ops/features/moving_jobs/domain/job_repository.dart';
import 'package:moving_ops/features/moving_jobs/domain/job_status.dart';
import 'package:moving_ops/features/moving_jobs/domain/moving_job.dart';
import 'package:moving_ops/features/task_logs/domain/task_log.dart';
import 'package:moving_ops/l10n/app_localizations.dart';

import 'package:moving_ops/features/reports/presentation/profit_loss_screen.dart';

import 'fix05_test.dart' show FakePnl;
import 'fix07_test.dart' show FakeForms, FakePicker, cat;
import 'fix08_test.dart' show FakeBreakdown;

MovingJob job(String n, JobStatus s, {int day = 23}) => MovingJob(
      id: 'id-$n', number: n, customerName: 'Pinned Test', customerPhone: '+251911223344', scheduledStart: DateTime.utc(2026, 11, day, 6),
      pickup: const Place(address: 'Bole, near Edna Mall'), destination: const Place(address: 'CMC, Woreda 03'), status: s, crew: const [],
      vehicleId: 'vehicle-$n', vehicleLabel: 'AA-3-12345 · Isuzu FSR 1',
    );

class FakeJobs implements JobRepository {
  FakeJobs(this.jobs);
  final List<MovingJob> jobs;
  @override
  Future<List<MovingJob>> myJobs() async => jobs;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class FakeAuth implements AuthRepository {
  int logouts = 0;
  @override
  Future<void> logout() async => logouts++;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class NoTasks implements TaskLogRepository {
  @override
  Future<List<TaskLog>> mine(String jobId, String employeeId) async => const [];
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

const driverPerms = {'jobs.read.assigned', 'jobs.status.update', 'jobs.complete.submit', 'gps.self.report', 'jobs.tasks.log', 'expenses.record.vehicle'};
UserSession session(AppRole role, Set<String> perms) => UserSession(userId: 'u1', fullName: 'Abebe Driver', role: role, permissions: perms, employeeId: 'e1', locale: 'en');

void main() {
  test('a confirmed job can be started by its driver', () {
    expect(JobStatus.confirmed.nextFieldStep, JobStatus.teamEnRoute);
  });

  group('driver home', () {
    late FakeAuth auth;
    Widget host(List<MovingJob> jobs, UserSession s) {
      auth = FakeAuth();
      return ProviderScope(
        overrides: [
          jobRepositoryProvider.overrideWithValue(FakeJobs(jobs)),
          authRepositoryProvider.overrideWithValue(auth),
          pendingSyncCountProvider.overrideWith((_) => Stream.value(0)),
          taskLogRepositoryProvider.overrideWithValue(NoTasks()),
          sessionProvider.overrideWith((_) => s),
        ],
        child: MaterialApp(
          theme: buildTheme(),
          locale: const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('am')],
          localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          home: const DriverHomeScreen(),
        ),
      );
    }

    void tall(WidgetTester t) {
      t.view.physicalSize = const Size(1080, 8000);
      t.view.devicePixelRatio = 2.7;
      addTearDown(t.view.reset);
    }

    testWidgets('Start on a confirmed job; Finish job at any started step; addresses; closed jobs folded', (t) async {
      tall(t);
      await t.pumpWidget(host([
        job('JOB-000001', JobStatus.cancelled, day: 21), job('JOB-000003', JobStatus.completed, day: 22),
        job('JOB-000007', JobStatus.confirmed), job('JOB-000008', JobStatus.loading),
      ], session(AppRole.driver, driverPerms)));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('next-JOB-000007')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('next-JOB-000007')), matching: find.text('Start job')), findsOneWidget);
      expect(find.byKey(const Key('finish-JOB-000008')), findsOneWidget); // loading → can finish now
      expect(find.byKey(const Key('next-JOB-000008')), findsOneWidget); // … or go to the next step
      expect(find.byKey(const Key('finish-JOB-000007')), findsNothing); // not started yet
      expect(find.textContaining('Bole, near Edna Mall'), findsNWidgets(2));
      expect(find.text('Finished and cancelled (2)'), findsOneWidget);
      expect(find.text('JOB-000001 — Pinned Test'), findsNothing); // folded
      expect(find.byKey(const Key('truck-expense')), findsOneWidget);
    });

    testWidgets('packers see the jobs but no Start / Finish buttons', (t) async {
      tall(t);
      await t.pumpWidget(host([job('JOB-000008', JobStatus.loading)], session(AppRole.packer, {'jobs.read.assigned', 'jobs.tasks.log'})));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('finish-JOB-000008')), findsNothing);
      expect(find.byKey(const Key('next-JOB-000008')), findsNothing);
      expect(find.byKey(const Key('truck-expense')), findsNothing);
    });

    testWidgets('Log out from the account menu', (t) async {
      tall(t);
      await t.pumpWidget(host([job('JOB-000007', JobStatus.confirmed)], session(AppRole.driver, driverPerms)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('account-menu')));
      await t.pumpAndSettle();
      expect(find.text('Abebe Driver'), findsOneWidget);
      await t.tap(find.byKey(const Key('logout')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-logout')));
      await t.pumpAndSettle();
      expect(auth.logouts, 1);
      final container = ProviderScope.containerOf(t.element(find.byType(Scaffold).first), listen: false);
      expect(container.read(sessionProvider), isNull); // → the router shows the login screen
    });
  });

  testWidgets('Profit & Loss shows the category › subcategory breakdown under the statement', (t) async {
    t.view.physicalSize = const Size(1080, 6000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: [profitLossRepositoryProvider.overrideWithValue(FakePnl()), breakdownRepositoryProvider.overrideWithValue(FakeBreakdown())],
      child: MaterialApp(theme: buildTheme(), home: ProfitLossScreen(today: DateTime.utc(2026, 11, 23))),
    ));
    await t.pumpAndSettle();
    expect(find.text('Where it came from and where it went'), findsOneWidget);
    expect(find.byKey(const Key('pie-card')), findsOneWidget);
    expect(find.text('Crew & labour'), findsWidgets);
    expect(find.byKey(const Key('sub-CREW-LABOR')), findsOneWidget);
  });

  group('driver truck expense', () {
    FakeForms driverForms() {
      final f = FakeForms();
      return f;
    }

    Widget host(FakeForms repo) => ProviderScope(
          overrides: [ledgerFormsRepositoryProvider.overrideWithValue(DriverForms(repo)), receiptPickerProvider.overrideWithValue(FakePicker())],
          child: MaterialApp(theme: buildTheme(), home: DriverExpenseScreen(today: DateTime.utc(2026, 11, 23))),
        );

    testWidgets('Fuel → amount → sent for approval → photo; repair needs a note', (t) async {
      t.view.physicalSize = const Size(1080, 2600);
      t.view.devicePixelRatio = 2.7;
      addTearDown(t.view.reset);
      final repo = driverForms();
      await t.pumpWidget(host(repo));
      await t.pumpAndSettle();
      expect(find.text('Fuel'), findsOneWidget);
      expect(find.text('Engine oil'), findsOneWidget);
      expect(find.text('Repair'), findsOneWidget);
      await t.tap(find.byKey(const Key('drv-VEHICLE_REPAIR')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('drv-amount')), '900');
      await t.tap(find.byKey(const Key('drv-save')));
      await t.pumpAndSettle();
      expect(find.text('Write what was repaired'), findsOneWidget);
      await t.tap(find.byKey(const Key('drv-FUEL_DAILY')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('drv-amount')), '2500');
      await t.tap(find.byKey(const Key('drv-save')));
      await t.pumpAndSettle();
      expect(repo.calls.single, 'monthly FUEL_DAILY 2500.00 t1');
      expect(find.text('Sent for approval'), findsOneWidget);
      await t.tap(find.byKey(const Key('gallery-m1')));
      await t.pumpAndSettle();
      expect(repo.uploads.single.$1, 'EXPENSE');
    });
  });
}

/// FakeForms seen by a driver: only his truck and the three truck categories.
class DriverForms extends FakeForms {
  DriverForms(this.inner);
  final FakeForms inner;
  @override
  List<String> get calls => inner.calls;
  @override
  List<(String, String, int)> get uploads => inner.uploads;
  @override
  Future<FormOptions> options() async => FormOptions(
        categories: [cat('FUEL_DAILY', 'Fuel (job)', 'DAILY', veh: true, kind: 'FUEL'), cat('VEHICLE_REPAIR', 'Vehicle repair', 'MONTHLY', veh: true), cat('ENGINE_OIL', 'Engine oil', 'MONTHLY', veh: true)],
        trucks: const [Truck(id: 't1', registration: 'AA-3-12345', name: 'Isuzu FSR 1')],
        canVehicle: true,
      );
  @override
  Future<List<MyExpense>> myExpenses() async => [MyExpense(id: 'x', category: 'Engine oil', categoryCode: 'ENGINE_OIL', amount: Money.parse('1800'), date: DateTime.utc(2026, 11, 20), status: 'APPROVED', vehicle: 'AA-3-12345')];
  @override
  Future<SavedEntry> recordMonthlyExpense({required ExpenseCategory category, required Money amount, required DateTime date, required String method, String? truckId, String? vendor, String? reference, String? note,
          ({String litres, String pricePerLitre, int odometerKm})? fuel}) =>
      inner.recordMonthlyExpense(category: category, amount: amount, date: date, method: method, truckId: truckId, vendor: vendor, reference: reference, note: note, fuel: fuel);
  @override
  Future<ReceiptRef> uploadReceipt(String ownerType, String ownerId, ReceiptFile file) => inner.uploadReceipt(ownerType, ownerId, file);
  @override
  Future<List<ReceiptRef>> receipts(String ownerType, String ownerId) => inner.receipts(ownerType, ownerId);
}
