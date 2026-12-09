import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/money/money.dart';

/// Fix 07 — what the "+ Income" / "+ Expense" screens work with.
/// (v1.6 pushed /ledger/new and /expenses/monthly, which did not exist → "Not found".)

class ExpenseCategory {
  const ExpenseCategory({required this.id, required this.code, required this.nameEn, required this.nameAm, required this.scope, required this.kind,
      this.requiresEmployee = false, this.requiresJob = false, this.requiresVehicle = false, this.sortOrder = 0});
  final String id, code, nameEn, nameAm, scope, kind;
  final bool requiresEmployee, requiresJob, requiresVehicle;
  final int sortOrder;
  bool get isDaily => scope == 'DAILY';
  bool get isFuel => kind == 'FUEL';
  String label(String locale) => locale == 'am' ? nameAm : nameEn;

  factory ExpenseCategory.fromJson(Map<String, dynamic> j) => ExpenseCategory(
        id: j['id'] as String, code: j['code'] as String, nameEn: j['nameEn'] as String, nameAm: j['nameAm'] as String? ?? j['nameEn'] as String,
        scope: j['scope'] as String, kind: j['kind'] as String, requiresEmployee: j['requiresEmployee'] as bool? ?? false,
        requiresJob: j['requiresJob'] as bool? ?? false, requiresVehicle: j['requiresVehicle'] as bool? ?? false, sortOrder: j['sortOrder'] as int? ?? 0,
      );
}

/// Icons for the category tiles (theme colours are applied by the widget).
IconData categoryIcon(String code) => switch (code) {
      'LABOR' => Icons.engineering_outlined,
      'PACKERS' => Icons.inventory_2_outlined,
      'SUPERVISOR' => Icons.supervisor_account_outlined,
      'DRIVER' => Icons.local_shipping_outlined,
      'COMPETITOR' => Icons.handshake_outlined,
      'JORDAN' => Icons.construction_outlined,
      'STAIRS' => Icons.stairs_outlined,
      'CONVEYOR' => Icons.conveyor_belt,
      'ADDITIONAL' => Icons.add_circle_outline,
      'BONUS_LABOR' || 'BONUS_PACKER' || 'BONUS_SUPERVISOR' || 'BONUS_DRIVER' => Icons.card_giftcard_outlined,
      'FUEL_DAILY' || 'FUEL_MONTHLY' => Icons.local_gas_station_outlined,
      'PAINT_MATERIALS' => Icons.format_paint_outlined,
      'VEHICLE_REPAIR' => Icons.build_outlined,
      'ENGINE_OIL' => Icons.oil_barrel_outlined,
      'HOUSE_RENT' => Icons.home_outlined,
      'DONATION' => Icons.volunteer_activism_outlined,
      'TAX_FEES' => Icons.receipt_long_outlined,
      'DAMAGE_SETTLEMENT' => Icons.report_problem_outlined,
      'SALARY' => Icons.badge_outlined,
      _ => Icons.more_horiz,
    };

/// The owner's daily sheet: Labor, Packers, Supervisor, Driver, Competitor, Jordan, Stairs, Conveyor,
/// Additional, Miscellaneous (sort 1–10) + Fuel for the work. Everything else daily goes under "More lines".
({List<ExpenseCategory> main, List<ExpenseCategory> more}) dailySheetLines(List<ExpenseCategory> all) {
  final daily = all.where((c) => c.isDaily).toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  final main = [...daily.where((c) => c.sortOrder <= 10), ...daily.where((c) => c.isFuel)];
  return (main: main, more: daily.where((c) => !main.contains(c)).toList());
}

class Person {
  const Person({required this.id, required this.name, this.role, this.monthlySalary});
  final String id, name;
  final String? role;
  final Money? monthlySalary;
}

class Truck {
  const Truck({required this.id, required this.registration, required this.name, this.odometerKm});
  final String id, registration, name;
  final int? odometerKm;
}

class JobChoice {
  const JobChoice({required this.id, required this.number, required this.customer, this.vehicleId, this.crew = const []});
  final String id, number, customer;
  final String? vehicleId;
  final List<Person> crew;
}

class FormOptions {
  const FormOptions({this.categories = const [], this.trucks = const [], this.salaried = const [], this.workers = const [], this.jobs = const [],
      this.canIncome = false, this.canDaily = false, this.canMonthly = false, this.canSalary = false, this.jobRequired = false, this.canVehicle = false});
  /// Fix 09: driver — fuel / engine oil / repair for his own truck only.
  final bool canVehicle;
  final List<ExpenseCategory> categories;
  final List<Truck> trucks;
  final List<Person> salaried, workers;
  final List<JobChoice> jobs;
  final bool canIncome, canDaily, canMonthly, canSalary, jobRequired;

  List<ExpenseCategory> get monthly => categories.where((c) => !c.isDaily).toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  factory FormOptions.fromJson(Map<String, dynamic> j) {
    Person person(Map<String, dynamic> p) => Person(id: p['id'] as String, name: p['fullName'] as String, role: p['role'] as String?,
        monthlySalary: p['monthlySalary'] == null ? null : Money.parse(p['monthlySalary'] as String));
    final can = (j['can'] as Map?)?.cast<String, dynamic>() ?? const {};
    return FormOptions(
      categories: ((j['categories'] as List?) ?? const []).cast<Map<String, dynamic>>().map(ExpenseCategory.fromJson).toList(),
      trucks: ((j['vehicles'] as List?) ?? const []).cast<Map<String, dynamic>>().map((v) => Truck(id: v['id'] as String, registration: v['registrationNumber'] as String, name: v['name'] as String, odometerKm: v['currentOdometerKm'] as int?)).toList(),
      salaried: ((j['employees'] as List?) ?? const []).cast<Map<String, dynamic>>().map(person).toList(),
      workers: ((j['workers'] as List?) ?? const []).cast<Map<String, dynamic>>().map(person).toList(),
      jobs: ((j['jobs'] as List?) ?? const []).cast<Map<String, dynamic>>().map((x) => JobChoice(
            id: x['id'] as String, number: x['number'] as String, customer: x['customer'] as String, vehicleId: x['vehicleId'] as String?,
            crew: ((x['crew'] as List?) ?? const []).cast<Map<String, dynamic>>().map(person).toList(),
          )).toList(),
      canIncome: can['income'] == true, canDaily: can['dailyExpense'] == true, canMonthly: can['monthlyExpense'] == true,
      canSalary: can['salary'] == true, jobRequired: can['jobRequired'] == true, canVehicle: can['vehicleExpense'] == true,
    );
  }
}

/// A job or a booking an income can be for.
class PaymentTarget {
  const PaymentTarget({required this.kind, required this.id, required this.number, required this.customer, required this.status, required this.total, required this.paid, required this.outstanding});
  final String kind, id, number, customer, status; // kind: JOB | APPOINTMENT
  final Money total, paid, outstanding;
  bool get isJob => kind == 'JOB';
  bool get isPaid => !outstanding.isNegative && outstanding == Money.zero;

  factory PaymentTarget.fromJson(Map<String, dynamic> j) => PaymentTarget(
        kind: j['kind'] as String, id: j['id'] as String, number: j['number'] as String, customer: j['customer'] as String, status: j['status'] as String,
        total: Money.parse(j['total'] as String), paid: Money.parse(j['paid'] as String), outstanding: Money.parse(j['outstanding'] as String),
      );
}

enum IncomeType { advance, partial, full }

extension IncomeTypeX on IncomeType {
  String toApi() => switch (this) { IncomeType.advance => 'ADVANCE', IncomeType.partial => 'PARTIAL', IncomeType.full => 'FINAL' };
  String label() => switch (this) { IncomeType.advance => 'Advance', IncomeType.partial => 'Partial', IncomeType.full => 'Full payment' };
}

const paymentMethods = {'CASH': 'Cash', 'TELEBIRR': 'Telebirr', 'CBE_BIRR': 'CBE Birr', 'BANK_TRANSFER': 'Bank transfer', 'CHEQUE': 'Cheque', 'OTHER': 'Other'};

/// One amount on the daily sheet (Labor may have several, one per person paid).
class SheetLine {
  SheetLine({required this.category, this.amount = '', this.employeeId});
  final ExpenseCategory category;
  String amount;
  String? employeeId;
  Money get value => Money.parse(RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(amount.trim()) ? amount.trim() : '0');
  bool get filled => value.value > Money.zero.value;
}

Money sheetTotal(Iterable<SheetLine> lines) => lines.fold(Money.zero, (s, l) => s + l.value);

/// Problems that stop saving the sheet (null = OK). Same rules as the server.
String? sheetProblem(Iterable<SheetLine> lines, {required String? jobId, required String? truckId, required bool jobRequired}) {
  final filled = lines.where((l) => l.filled).toList();
  if (filled.isEmpty) return 'Enter at least one amount';
  if ((jobRequired || filled.any((l) => l.category.requiresJob)) && jobId == null) return 'Choose the job';
  for (final l in filled) {
    if (l.category.requiresEmployee && l.employeeId == null) return '${l.category.nameEn}: choose who was paid';
  }
  if (filled.any((l) => l.category.requiresVehicle) && truckId == null) return 'Fuel: choose the truck';
  return null;
}

/// What was saved — receipt photos are attached to it afterwards.
class SavedEntry {
  const SavedEntry({required this.ownerType, required this.ownerId, required this.title, required this.amount, this.detail});
  final String ownerType; // PAYMENT | EXPENSE | SALARY_PAYMENT
  final String ownerId, title;
  final Money amount;
  final String? detail;
}

class ReceiptRef {
  const ReceiptRef({required this.id, required this.mimeType});
  final String id, mimeType;
  bool get isPdf => mimeType == 'application/pdf';
}

class ReceiptFile {
  const ReceiptFile({required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;
}

abstract interface class LedgerFormsRepository {
  Future<FormOptions> options();
  Future<List<PaymentTarget>> paymentTargets(String query);
  Future<SavedEntry> recordIncome({required PaymentTarget target, required IncomeType type, required String method, required Money amount, String? reference, required DateTime receivedAt, String? note});
  Future<List<SavedEntry>> recordDailySheet({required DateTime date, required String method, String? jobId, String? truckId, String? note, required List<SheetLine> lines});
  Future<SavedEntry> recordMonthlyExpense({required ExpenseCategory category, required Money amount, required DateTime date, required String method, String? truckId, String? vendor, String? reference, String? note,
      ({String litres, String pricePerLitre, int odometerKm})? fuel});
  Future<SavedEntry> recordSalary({required Person employee, required int year, required int month, required Money gross, Money? allowances, ({String method, String? reference})? paidNow});
  Future<ReceiptRef> uploadReceipt(String ownerType, String ownerId, ReceiptFile file);
  Future<List<ReceiptRef>> receipts(String ownerType, String ownerId);
  Future<Uint8List> receiptBytes(String receiptId);
  /// Fix 09: what I recorded, with approval status.
  Future<List<MyExpense>> myExpenses();
}

/// Fix 09 — one of "My expenses" (driver / supervisor).
class MyExpense {
  const MyExpense({required this.id, required this.category, required this.categoryCode, required this.amount, required this.date, required this.status, this.vehicle, this.note, this.rejectionReason, this.receipts = 0});
  final String id, category, categoryCode, status; // PENDING | APPROVED | REJECTED | VOIDED
  final Money amount;
  final DateTime date;
  final String? vehicle, note, rejectionReason;
  final int receipts;

  factory MyExpense.fromJson(Map<String, dynamic> j) => MyExpense(
        id: j['id'] as String, category: j['category'] as String, categoryCode: j['categoryCode'] as String, amount: Money.parse('${j['amount']}'),
        date: DateTime.parse('${j['date']}T00:00:00Z'), status: j['status'] as String, vehicle: j['vehicle'] as String?, note: j['note'] as String?,
        rejectionReason: j['rejectionReason'] as String?, receipts: j['receipts'] as int? ?? 0,
      );
}
