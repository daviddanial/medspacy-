import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/money/money.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/ledger/domain/ledger_forms.dart';
import 'package:moving_ops/features/ledger/presentation/new_expense_screen.dart';
import 'package:moving_ops/features/ledger/presentation/new_income_screen.dart';
import 'package:moving_ops/features/ledger/presentation/receipt_photos.dart';

final today = DateTime.utc(2026, 11, 22);
int _o = 0;
ExpenseCategory cat(String code, String name, String scope, {bool emp = false, bool job = false, bool veh = false, String kind = 'OPERATIONAL'}) =>
    ExpenseCategory(id: 'c-$code', code: code, nameEn: name, nameAm: name, scope: scope, kind: kind, requiresEmployee: emp, requiresJob: job, requiresVehicle: veh, sortOrder: ++_o);

final categories = () {
  _o = 0;
  return [
    cat('LABOR', 'Labor', 'DAILY', emp: true, job: true, kind: 'WAGE'), cat('PACKERS', 'Packers', 'DAILY', emp: true, job: true, kind: 'WAGE'),
    cat('SUPERVISOR', 'Supervisor', 'DAILY', job: true), cat('DRIVER', 'Driver', 'DAILY', job: true), cat('COMPETITOR', 'Competitor', 'DAILY', job: true),
    cat('JORDAN', 'Jordan', 'DAILY', job: true), cat('STAIRS', 'Stairs', 'DAILY', job: true), cat('CONVEYOR', 'Conveyor', 'DAILY', job: true),
    cat('ADDITIONAL', 'Additional', 'DAILY', job: true), cat('MISC', 'Miscellaneous', 'DAILY', kind: 'OTHER'),
    cat('BONUS_LABOR', 'Labor bonus', 'DAILY', emp: true, job: true, kind: 'BONUS'), cat('FUEL_DAILY', 'Fuel (job)', 'DAILY', veh: true, kind: 'FUEL'),
    cat('FUEL_MONTHLY', 'Fuel', 'MONTHLY', veh: true, kind: 'FUEL'), cat('PAINT_MATERIALS', 'Paints & packing materials', 'MONTHLY'), cat('VEHICLE_REPAIR', 'Vehicle repair', 'MONTHLY', veh: true),
    cat('ENGINE_OIL', 'Engine oil', 'MONTHLY', veh: true), cat('HOUSE_RENT', 'House rent', 'MONTHLY', kind: 'RENT'), cat('DONATION', 'Donations', 'MONTHLY'), cat('OTHER_MONTHLY', 'Other', 'MONTHLY'),
  ];
}();

const abebe = Person(id: 'e1', name: 'Abebe', role: 'PACKER');
const selam = Person(id: 'e2', name: 'Selam', role: 'SUPERVISOR', monthlySalary: null);

class FakeForms implements LedgerFormsRepository {
  final calls = <String>[];
  List<SheetLine>? sheet;
  String? sheetJob, sheetTruck;
  final uploads = <(String, String, int)>[];
  final _receipts = <String, List<ReceiptRef>>{};

  @override
  Future<FormOptions> options() async => FormOptions(
        categories: categories, trucks: const [Truck(id: 't1', registration: 'AA-3-12345', name: 'Isuzu FSR 1', odometerKm: 120500)],
        salaried: [Person(id: 'e2', name: 'Selam', role: 'SUPERVISOR', monthlySalary: Money.parse('9000'))], workers: const [abebe, selam],
        jobs: const [JobChoice(id: 'j1', number: 'JOB-000003', customer: 'Flow Test Two', vehicleId: 't1', crew: [abebe])],
        canIncome: true, canDaily: true, canMonthly: true, canSalary: true,
      );

  @override
  Future<List<PaymentTarget>> paymentTargets(String query) async => [
        PaymentTarget(kind: 'JOB', id: 'j1', number: 'JOB-000003', customer: 'Flow Test Two', status: 'COMPLETED', total: Money.parse('18000'), paid: Money.parse('5000'), outstanding: Money.parse('13000')),
        PaymentTarget(kind: 'APPOINTMENT', id: 'a7', number: 'APT-000007', customer: 'shhhjj', status: 'PENDING', total: Money.parse('15000'), paid: Money.zero, outstanding: Money.parse('15000')),
      ];

  @override
  Future<SavedEntry> recordIncome({required PaymentTarget target, required IncomeType type, required String method, required Money amount, String? reference, required DateTime receivedAt, String? note}) async {
    calls.add('income ${target.number} ${type.toApi()} $method ${amount.toApi()} ${reference ?? ''}');
    return SavedEntry(ownerType: 'PAYMENT', ownerId: 'p1', title: '${type.label()} · ${target.number}', amount: amount, detail: 'Receipt RCP-000042 · Balance now 0.00 ETB');
  }

  @override
  Future<List<SavedEntry>> recordDailySheet({required DateTime date, required String method, String? jobId, String? truckId, String? note, required List<SheetLine> lines}) async {
    sheet = lines.where((l) => l.filled).toList();
    sheetJob = jobId;
    sheetTruck = truckId;
    return [for (var i = 0; i < sheet!.length; i++) SavedEntry(ownerType: 'EXPENSE', ownerId: 'x$i', title: sheet![i].category.nameEn, amount: sheet![i].value)];
  }

  @override
  Future<SavedEntry> recordMonthlyExpense({required ExpenseCategory category, required Money amount, required DateTime date, required String method, String? truckId, String? vendor, String? reference, String? note,
      ({String litres, String pricePerLitre, int odometerKm})? fuel}) async {
    calls.add('monthly ${category.code} ${amount.toApi()} ${truckId ?? ''}');
    return SavedEntry(ownerType: 'EXPENSE', ownerId: 'm1', title: category.nameEn, amount: amount, detail: 'EXP-000077');
  }

  @override
  Future<SavedEntry> recordSalary({required Person employee, required int year, required int month, required Money gross, Money? allowances, ({String method, String? reference})? paidNow}) async {
    calls.add('salary ${employee.name} $year-$month ${gross.toApi()} ${paidNow?.method}');
    return SavedEntry(ownerType: 'SALARY_PAYMENT', ownerId: 's1', title: 'Salary · ${employee.name}', amount: Money.parse('7500'));
  }

  @override
  Future<ReceiptRef> uploadReceipt(String ownerType, String ownerId, ReceiptFile file) async {
    uploads.add((ownerType, ownerId, file.bytes.length));
    final r = ReceiptRef(id: 'r${uploads.length}', mimeType: 'image/jpeg');
    (_receipts[ownerId] ??= []).add(r);
    return r;
  }

  @override
  Future<List<ReceiptRef>> receipts(String ownerType, String ownerId) async => List.of(_receipts[ownerId] ?? const []);
  @override
  Future<Uint8List> receiptBytes(String receiptId) async => Uint8List(0);
  final mine = <MyExpense>[];
  @override
  Future<List<MyExpense>> myExpenses() async => List.of(mine);
}

class FakePicker implements ReceiptPicker {
  @override
  Future<ReceiptFile?> camera() async => ReceiptFile(bytes: Uint8List.fromList([0xff, 0xd8, 0xff, 1, 2, 3]), name: 'cam.jpg');
  @override
  Future<ReceiptFile?> gallery() async => ReceiptFile(bytes: Uint8List.fromList([0xff, 0xd8, 0xff, 9]), name: 'shot.jpg');
}

Widget host(Widget screen, FakeForms repo, {MediaQueryData? mq}) => ProviderScope(
      overrides: [ledgerFormsRepositoryProvider.overrideWithValue(repo), receiptPickerProvider.overrideWithValue(FakePicker())],
      child: MaterialApp(theme: buildTheme(), home: mq == null ? screen : MediaQuery(data: mq, child: screen)),
    );

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 2376);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
}

Future<void> pickFromDropdown(WidgetTester t, Key key, String item) async {
  await t.ensureVisible(find.byKey(key));
  await t.pumpAndSettle();
  await t.tap(find.byKey(key));
  await t.pumpAndSettle();
  await t.tap(find.text(item).last);
  await t.pumpAndSettle();
}

void main() {
  group('rules', () {
    test("the daily sheet is the owner's 10 lines + fuel; bonuses go under More", () {
      final s = dailySheetLines(categories);
      expect(s.main.map((c) => c.code), ['LABOR', 'PACKERS', 'SUPERVISOR', 'DRIVER', 'COMPETITOR', 'JORDAN', 'STAIRS', 'CONVEYOR', 'ADDITIONAL', 'MISC', 'FUEL_DAILY']);
      expect(s.more.map((c) => c.code), ['BONUS_LABOR']);
    });
    test('the sheet says what is missing, like the server', () {
      final labor = SheetLine(category: categories[0], amount: '1000');
      final misc = SheetLine(category: categories[9], amount: '50');
      final fuel = SheetLine(category: categories[11], amount: '800');
      expect(sheetProblem([SheetLine(category: categories[0])], jobId: 'j', truckId: null, jobRequired: false), 'Enter at least one amount');
      expect(sheetProblem([misc], jobId: null, truckId: null, jobRequired: false), isNull); // misc needs no job
      expect(sheetProblem([labor], jobId: null, truckId: null, jobRequired: false), 'Choose the job');
      expect(sheetProblem([labor], jobId: 'j', truckId: null, jobRequired: false), 'Labor: choose who was paid');
      labor.employeeId = 'e1';
      expect(sheetProblem([labor, fuel], jobId: 'j', truckId: null, jobRequired: false), 'Fuel: choose the truck');
      expect(sheetProblem([labor, fuel], jobId: 'j', truckId: 't1', jobRequired: false), isNull);
      expect(sheetTotal([labor, fuel, misc, SheetLine(category: categories[2], amount: 'abc')]).toApi(), '1850.00');
    });
    test('form options from the server', () {
      final o = FormOptions.fromJson({
        'categories': [{'id': 'c', 'code': 'LABOR', 'nameEn': 'Labor', 'nameAm': 'ጉልበት', 'scope': 'DAILY', 'kind': 'WAGE', 'requiresEmployee': true, 'requiresJob': true, 'requiresVehicle': false, 'sortOrder': 1}],
        'vehicles': [{'id': 'v', 'registrationNumber': 'AA-1', 'name': 'T', 'currentOdometerKm': 10}],
        'employees': [{'id': 'e', 'fullName': 'Selam', 'role': 'SUPERVISOR', 'monthlySalary': '9000.00'}],
        'workers': [], 'jobs': [{'id': 'j', 'number': 'JOB-1', 'customer': 'X', 'vehicleId': 'v', 'crew': [{'id': 'e', 'fullName': 'Selam', 'role': 'SUPERVISOR'}]}],
        'can': {'income': true, 'dailyExpense': true, 'monthlyExpense': false, 'salary': false, 'jobRequired': true},
      });
      expect([o.categories.single.requiresEmployee, o.salaried.single.monthlySalary!.toApi(), o.jobs.single.crew.single.name, o.canMonthly, o.jobRequired], [true, '9000.00', 'Selam', false, true]);
    });
  });

  testWidgets('daily sheet: numbered lines, live total, person for Labor, fuel on the job truck, then a photo', (t) async {
    phone(t);
    final repo = FakeForms();
    await t.pumpWidget(host(NewExpenseScreen(today: today), repo));
    await t.pumpAndSettle();
    for (final name in ['Labor', 'Packers', 'Supervisor', 'Driver', 'Competitor', 'Jordan', 'Stairs', 'Conveyor', 'Additional', 'Miscellaneous', 'Fuel for the work']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('11'), findsOneWidget); // numbered like the paper sheet
    expect(find.text('JOB-000003 · Flow Test Two'), findsOneWidget); // today's only job is chosen for you
    await t.enterText(find.byKey(const Key('amount-LABOR')), '1000');
    await t.enterText(find.byKey(const Key('amount-STAIRS')), '300');
    await t.ensureVisible(find.byKey(const Key('amount-FUEL_DAILY')));
    await t.enterText(find.byKey(const Key('amount-FUEL_DAILY')), '800');
    await t.pumpAndSettle();
    expect(find.text('2,100.00 ETB'), findsWidgets); // total + button
    await t.tap(find.byKey(const Key('save-sheet')));
    await t.pumpAndSettle();
    expect(find.text('Labor: choose who was paid'), findsOneWidget);
    await pickFromDropdown(t, const Key('person-LABOR'), 'Abebe · packer');
    await t.tap(find.byKey(const Key('save-sheet')));
    await t.pumpAndSettle();
    expect(repo.sheet!.map((l) => '${l.category.code}:${l.value.toApi()}:${l.employeeId}'), ['LABOR:1000.00:e1', 'STAIRS:300.00:null', 'FUEL_DAILY:800.00:null']);
    expect([repo.sheetJob, repo.sheetTruck], ['j1', 't1']); // fuel on the job's truck
    expect(find.text('Saved 3 lines · 2,100.00 ETB'), findsOneWidget);
    await t.tap(find.byTooltip('Take photo').first);
    await t.pumpAndSettle();
    expect(repo.uploads.single, ('EXPENSE', 'x0', 6));
  });

  testWidgets('monthly: icon tiles with Salary first; House rent saved, then a receipt photo', (t) async {
    phone(t);
    final repo = FakeForms();
    await t.pumpWidget(host(NewExpenseScreen(initialMode: ExpenseMode.monthly, today: today), repo));
    await t.pumpAndSettle();
    final names = ['Salary', 'Fuel', 'Paints & packing materials', 'Vehicle repair', 'Engine oil', 'House rent', 'Donations', 'Other'];
    for (final n in names) {
      expect(find.text(n), findsOneWidget, reason: n);
    }
    expect(t.getTopLeft(find.text('Salary')).dy, lessThan(t.getTopLeft(find.text('House rent')).dy));
    await t.tap(find.text('House rent'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('monthly-amount')), '15500');
    await t.tap(find.byKey(const Key('save-monthly')));
    await t.pumpAndSettle();
    expect(repo.calls.single, 'monthly HOUSE_RENT 15500.00 ');
    expect(find.text('Receipt / bank screenshot (optional)'), findsOneWidget);
    await t.tap(find.byKey(const Key('gallery-m1')));
    await t.pumpAndSettle();
    expect(find.text('Photo 1'), findsOneWidget);
  });

  testWidgets('monthly: salary prefilled from the employee, paid now; repair needs a truck', (t) async {
    phone(t);
    final repo = FakeForms();
    await t.pumpWidget(host(NewExpenseScreen(initialMode: ExpenseMode.monthly, today: today), repo));
    await t.pumpAndSettle();
    await t.tap(find.text('Salary'));
    await t.pumpAndSettle();
    await pickFromDropdown(t, const Key('salary-employee'), 'Selam · supervisor');
    expect(find.text('9000.00'), findsOneWidget);
    await t.tap(find.text('October 2026'));
    await t.tap(find.text('Bank transfer'));
    await t.tap(find.byKey(const Key('save-monthly')));
    await t.pumpAndSettle();
    expect(repo.calls.single, 'salary Selam 2026-10 9000.00 BANK_TRANSFER');
    await t.tap(find.text('Add another'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('expense-mode')).hitTestable().first, warnIfMissed: false);
    await t.tap(find.text('Monthly'));
    await t.pumpAndSettle();
    await t.tap(find.text('Vehicle repair'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('monthly-amount')), '4000');
    await t.tap(find.byKey(const Key('save-monthly')));
    await t.pumpAndSettle();
    expect(find.text('Choose the truck'), findsOneWidget);
  });

  testWidgets('income: completed job → Full payment fills the balance; bank needs a reference; then the screenshot', (t) async {
    phone(t);
    final repo = FakeForms();
    await t.pumpWidget(host(NewIncomeScreen(now: DateTime(2026, 11, 22, 10)), repo));
    await t.pumpAndSettle();
    expect(find.text('completed · balance 13,000.00 ETB'), findsOneWidget);
    await t.tap(find.byKey(const Key('target-JOB-000003')));
    await t.pumpAndSettle();
    expect(t.widget<ChoiceChip>(find.byKey(const Key('type-full'))).selected, isTrue);
    expect(find.text('13000.00'), findsOneWidget);
    await t.tap(find.byKey(const Key('method-BANK_TRANSFER')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('save-income')));
    await t.pumpAndSettle();
    expect(find.text('Needed for bank and mobile payments'), findsOneWidget);
    await t.enterText(find.byKey(const Key('income-ref')), 'FT2611XYZ');
    await t.tap(find.byKey(const Key('save-income')));
    await t.pumpAndSettle();
    expect(repo.calls.single, 'income JOB-000003 FINAL BANK_TRANSFER 13000.00 FT2611XYZ');
    expect(find.textContaining('Balance now 0.00'), findsOneWidget);
    await t.tap(find.byKey(const Key('camera-p1')));
    await t.pumpAndSettle();
    expect(repo.uploads.single, ('PAYMENT', 'p1', 6));
  });

  testWidgets('income: a booking can only take an advance or partial; more than the balance is refused', (t) async {
    phone(t);
    await t.pumpWidget(host(NewIncomeScreen(now: DateTime(2026, 11, 22, 10)), FakeForms()));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('target-APT-000007')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('type-full')), findsNothing);
    expect(t.widget<ChoiceChip>(find.byKey(const Key('type-advance'))).selected, isTrue);
    await t.enterText(find.byKey(const Key('income-amount')), '20000');
    await t.tap(find.byKey(const Key('save-income')));
    await t.pumpAndSettle();
    expect(find.text('More than the balance (15,000.00 ETB)'), findsOneWidget);
  });

  for (final (name, screen) in [
    ('daily sheet', NewExpenseScreen(today: today)),
    ('monthly tiles', NewExpenseScreen(initialMode: ExpenseMode.monthly, today: today)),
    ('income', NewIncomeScreen(now: DateTime(2026, 11, 22))),
  ]) {
    testWidgets('$name at 360 dp, text 1.6× — no overflow', (t) async {
      t.view.physicalSize = const Size(720, 1520);
      t.view.devicePixelRatio = 2.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(screen, FakeForms(), mq: const MediaQueryData(size: Size(360, 760), textScaler: TextScaler.linear(1.6))));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }
}
