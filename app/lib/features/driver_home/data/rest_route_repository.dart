import 'package:dio/dio.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/api/api_exception.dart';
import '../domain/route_plan.dart';

class RestRouteRepository implements RouteRepository {
  RestRouteRepository(this._dio);
  final Dio _dio;

  @override
  Future<RoadRoute> route(List<LatLng> points) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/geo/route', queryParameters: {
        'points': points.map((p) => '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}').join(';'),
      });
      return RoadRoute.fromJson(r.data!);
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
