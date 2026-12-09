import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/money/money.dart';
import '../domain/ledger.dart';

/// Fix 05 — talks to GET /ledger/month and GET /ledger/entries (server module added in v1.7).
/// Before v1.7 the provider threw "override ledgerRepositoryProvider" and builds that wired their own
/// calls hit a 404 — that is the "DioException [bad response] … 404" on the Ledger screen.
class RestLedgerRepository implements LedgerRepository {
  RestLedgerRepository(this._dio);
  final Dio _dio;

  @override
  Future<LedgerMonth> month(int year, int month) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/ledger/month', queryParameters: {'year': year, 'month': month});
      return ledgerMonthFromJson(r.data!);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<List<LedgerEntry>> entries(LedgerKind kind, int year, int month, {String? scope}) async {
    try {
      final r = await _dio.get<List<dynamic>>('/ledger/entries', queryParameters: {'kind': kind.name, 'year': year, 'month': month, if (scope != null) 'scope': scope});
      return r.data!.cast<Map<String, dynamic>>().map(ledgerEntryFromJson).toList();
    } catch (e) {
      throw mapDioError(e);
    }
  }
}

LedgerMonth ledgerMonthFromJson(Map<String, dynamic> j) => LedgerMonth(
      cashIn: Money.parse(j['cashIn'] as String), cashOut: Money.parse(j['cashOut'] as String),
      incomeCount: j['incomeCount'] as int, expenseCount: j['expenseCount'] as int,
    );

LedgerEntry ledgerEntryFromJson(Map<String, dynamic> j) => LedgerEntry(
      id: j['id'] as String,
      kind: j['kind'] == 'income' ? LedgerKind.income : LedgerKind.expense,
      title: j['title'] as String,
      date: DateTime.parse('${j['date']}T00:00:00Z'),
      amount: Money.parse(j['amount'] as String),
      jobNumber: j['jobNumber'] as String?, method: j['method'] as String?, type: j['type'] as String?, note: j['note'] as String?,
      finalized: j['finalized'] as bool? ?? false,
      ownerType: j['ownerType'] as String?, scope: j['scope'] as String?, categoryCode: j['categoryCode'] as String?, receipts: j['receipts'] as int? ?? 0,
    );
