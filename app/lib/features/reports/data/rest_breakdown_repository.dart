import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/money/money.dart';
import '../domain/breakdown.dart';
import '../domain/period_report.dart';

class RestBreakdownRepository implements BreakdownRepository {
  RestBreakdownRepository(this._dio);
  final Dio _dio;

  @override
  Future<Breakdown> load(ReportQuery q, {String locale = 'en'}) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/reports/breakdown', queryParameters: q.toApi());
      return Breakdown.fromJson(r.data!, locale: locale);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<List<BreakdownEntry>> entries(ReportQuery q, {required String category, required String subcategory}) async {
    try {
      final r = await _dio.get<List<dynamic>>('/reports/breakdown/entries', queryParameters: {...q.toApi(), 'category': category, 'subcategory': subcategory});
      return [
        for (final e in r.data!.cast<Map<String, dynamic>>())
          BreakdownEntry(date: DateTime.parse('${e['date']}T00:00:00Z'), title: e['title'] as String, reference: e['reference'] as String? ?? '', amount: Money.parse(e['amount'] as String), note: e['note'] as String?),
      ];
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
