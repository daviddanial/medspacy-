import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/money/money.dart';
import '../../reports/domain/period_report.dart' show ymd;
import '../domain/ledger_forms.dart';

/// Fix 07 — REST implementation (online; each save carries an operationId so a retry never doubles).
class RestLedgerFormsRepository implements LedgerFormsRepository {
  RestLedgerFormsRepository(this._dio);
  final Dio _dio;
  static const _uuid = Uuid();

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<FormOptions> options() => _call(() async => FormOptions.fromJson((await _dio.get<Map<String, dynamic>>('/ledger/form-options')).data!));

  @override
  Future<List<PaymentTarget>> paymentTargets(String query) => _call(() async {
        final r = await _dio.get<List<dynamic>>('/ledger/payment-targets', queryParameters: {if (query.trim().isNotEmpty) 'q': query.trim()});
        return r.data!.cast<Map<String, dynamic>>().map(PaymentTarget.fromJson).toList();
      });

  @override
  Future<SavedEntry> recordIncome({required PaymentTarget target, required IncomeType type, required String method, required Money amount, String? reference, required DateTime receivedAt, String? note}) =>
      _call(() async {
        final r = await _dio.post<Map<String, dynamic>>('/payments', data: {
          if (target.isJob) 'jobId': target.id else 'appointmentId': target.id,
          'type': type.toApi(), 'method': method, 'amount': amount.toApi(), 'receivedAt': receivedAt.toUtc().toIso8601String(), 'operationId': _uuid.v4(),
          if (reference != null && reference.trim().isNotEmpty) 'transactionRef': reference.trim(),
          if (note != null && note.trim().isNotEmpty) 'notes': note.trim(),
        });
        final p = (r.data!['payment'] as Map).cast<String, dynamic>();
        final left = (r.data!['balance'] as Map?)?['outstanding'] as String?;
        return SavedEntry(ownerType: 'PAYMENT', ownerId: p['id'] as String, title: '${type.label()} · ${target.number} · ${target.customer}', amount: amount,
            detail: [if (p['receiptNumber'] != null) 'Receipt ${p['receiptNumber']}', if (left != null) 'Balance now ${Money.parse(left).format()}'].join(' · '));
      });

  @override
  Future<List<SavedEntry>> recordDailySheet({required DateTime date, required String method, String? jobId, String? truckId, String? note, required List<SheetLine> lines}) => _call(() async {
        final filled = lines.where((l) => l.filled).toList();
        final r = await _dio.post<Map<String, dynamic>>('/expenses/sheet', data: {
          'expenseDate': ymd(date), 'paymentMethod': method, 'operationId': _uuid.v4(),
          if (jobId != null) 'jobId': jobId, if (truckId != null) 'vehicleId': truckId, if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
          'lines': [for (final l in filled) {'categoryId': l.category.id, 'amount': l.value.toApi(), if (l.employeeId != null) 'employeeId': l.employeeId}],
        });
        final saved = (r.data!['expenses'] as List).cast<Map<String, dynamic>>();
        return [
          for (var i = 0; i < saved.length; i++)
            SavedEntry(ownerType: 'EXPENSE', ownerId: saved[i]['id'] as String, title: i < filled.length ? filled[i].category.nameEn : 'Expense', amount: Money.parse(saved[i]['amount'].toString()), detail: saved[i]['number'] as String?),
        ];
      });

  @override
  Future<SavedEntry> recordMonthlyExpense({required ExpenseCategory category, required Money amount, required DateTime date, required String method, String? truckId, String? vendor, String? reference, String? note,
          ({String litres, String pricePerLitre, int odometerKm})? fuel}) =>
      _call(() async {
        final r = await _dio.post<Map<String, dynamic>>('/expenses', data: {
          'categoryId': category.id, 'amount': amount.toApi(), 'expenseDate': ymd(date), 'paymentMethod': method, 'operationId': _uuid.v4(),
          if (truckId != null) 'vehicleId': truckId, if (vendor != null && vendor.trim().isNotEmpty) 'vendor': vendor.trim(),
          if (reference != null && reference.trim().isNotEmpty) 'receiptNumber': reference.trim(), if (note != null && note.trim().isNotEmpty) 'description': note.trim(),
          if (fuel != null && truckId != null)
            'fuel': {'vehicleId': truckId, 'litres': fuel.litres, 'pricePerLitre': fuel.pricePerLitre, 'odometerKm': fuel.odometerKm, 'filledAt': DateTime.now().toUtc().toIso8601String()},
        });
        return SavedEntry(ownerType: 'EXPENSE', ownerId: r.data!['id'] as String, title: category.nameEn, amount: amount, detail: r.data!['number'] as String?);
      });

  @override
  Future<SavedEntry> recordSalary({required Person employee, required int year, required int month, required Money gross, Money? allowances, ({String method, String? reference})? paidNow}) => _call(() async {
        final r = await _dio.post<Map<String, dynamic>>('/ledger/salary', data: {
          'employeeId': employee.id, 'periodYear': year, 'periodMonth': month, 'grossSalary': gross.toApi(), if (allowances != null) 'allowances': allowances.toApi(),
          if (paidNow != null) 'paidNow': {'method': paidNow.method, if (paidNow.reference != null && paidNow.reference!.isNotEmpty) 'reference': paidNow.reference, 'paidAt': DateTime.now().toUtc().toIso8601String()},
        });
        final d = r.data!;
        final net = Money.parse(d['netPayable'] as String);
        return SavedEntry(
          ownerType: 'SALARY_PAYMENT', ownerId: (d['salaryPaymentId'] ?? '') as String, title: 'Salary · ${employee.name}', amount: net,
          detail: 'Gross ${Money.parse(d['grossSalary'] as String).format()} · tax ${Money.parse(d['incomeTax'] as String).format()} · pension ${Money.parse(d['pensionEmployee'] as String).format()} · net ${net.format()}${d['salaryPaymentId'] == null ? ' · not paid yet' : ''}',
        );
      });

  @override
  Future<ReceiptRef> uploadReceipt(String ownerType, String ownerId, ReceiptFile file) => _call(() async {
        final form = FormData.fromMap({'ownerType': ownerType, 'ownerId': ownerId, 'file': MultipartFile.fromBytes(file.bytes, filename: file.name)});
        final r = await _dio.post<Map<String, dynamic>>('/receipts', data: form);
        return ReceiptRef(id: r.data!['id'] as String, mimeType: r.data!['mimeType'] as String);
      });

  @override
  Future<List<ReceiptRef>> receipts(String ownerType, String ownerId) => _call(() async {
        final r = await _dio.get<List<dynamic>>('/receipts', queryParameters: {'ownerType': ownerType, 'ownerId': ownerId});
        return r.data!.cast<Map<String, dynamic>>().map((x) => ReceiptRef(id: x['id'] as String, mimeType: x['mimeType'] as String)).toList();
      });

  @override
  Future<List<MyExpense>> myExpenses() => _call(() async {
        final r = await _dio.get<List<dynamic>>('/expenses/mine');
        return r.data!.cast<Map<String, dynamic>>().map(MyExpense.fromJson).toList();
      });

  @override
  Future<Uint8List> receiptBytes(String receiptId) => _call(() async {
        final r = await _dio.get<List<int>>('/receipts/$receiptId/file', options: Options(responseType: ResponseType.bytes));
        return Uint8List.fromList(r.data!);
      });
}
