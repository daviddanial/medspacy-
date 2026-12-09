import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../domain/profit_loss.dart';

class RestProfitLossRepository implements ProfitLossRepository {
  RestProfitLossRepository(this._dio);
  final Dio _dio;

  @override
  Future<ProfitLoss> load(PnlQuery q, {String locale = 'en'}) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/reports/profit-loss-period', queryParameters: q.toApi());
      return ProfitLoss.fromJson(r.data!, locale: locale);
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
