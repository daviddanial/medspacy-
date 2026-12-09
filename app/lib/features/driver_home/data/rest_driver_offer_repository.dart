import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../domain/driver_offer.dart';

/// REST side of the driver offers board. Server routes are under
/// `/api/v1/driver/offers` (Fix 13/14).
class RestDriverOfferRepository implements DriverOfferRepository {
  RestDriverOfferRepository(this._dio);
  final Dio _dio;

  @override
  Future<List<DriverOffer>> offers() async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/driver/offers');
      final items = (r.data?['items'] as List?) ?? const [];
      return items.map((e) => DriverOffer.fromJson((e as Map).cast<String, dynamic>())).toList();
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<AcceptResult> accept(DriverOffer offer) async {
    try {
      final r = await _dio.post<Map<String, dynamic>>(
        '/driver/offers/${offer.kind.toLowerCase()}/${offer.id}/accept',
      );
      final d = r.data ?? const {};
      return (isJob: d['state'] == 'JOB', jobNumber: d['jobNumber'] as String?);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<void> giveBack({required String kind, required String id}) async {
    try {
      await _dio.post<Map<String, dynamic>>('/driver/offers/$kind/$id/give-back');
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
