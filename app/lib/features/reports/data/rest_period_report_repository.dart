import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../domain/period_report.dart';

class RestPeriodReportRepository implements PeriodReportRepository {
  RestPeriodReportRepository(this._dio);
  final Dio _dio;

  @override
  Future<PeriodReport> load(ReportQuery q, {String locale = 'en'}) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/reports/period-summary', queryParameters: q.toApi());
      return PeriodReport.fromJson(r.data!, locale: locale);
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
