import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../domain/picked_location.dart';

class RestGeoRepository implements GeoRepository {
  RestGeoRepository(this._dio);
  final Dio _dio;

  @override
  Future<List<GeoSearchResult>> search(String query, {double? nearLat, double? nearLng}) async {
    if (query.trim().length < 3) return const [];
    try {
      final r = await _dio.get<List<dynamic>>('/geo/search', queryParameters: {'q': query, if (nearLat != null) 'lat': nearLat, if (nearLng != null) 'lng': nearLng});
      return r.data!
          .cast<Map<String, dynamic>>()
          .map((m) => GeoSearchResult(label: m['label'] as String, lat: (m['lat'] as num).toDouble(), lng: (m['lng'] as num).toDouble()))
          .toList();
    } on DioException catch (e) {
      // Fix 08: v1.7 returned [] here, so a server without place search looked like "search does nothing".
      if (e.response?.statusCode == 503) throw const ServerFailure('Place search is not set up on the server. Paste a map link or coordinates, or move the map.');
      throw mapDioError(e);
    }
  }

  /// Fix 15: GET /geo/reverse → {label, lat, lng} or null.
  @override
  Future<GeoSearchResult?> reverse(double lat, double lng) async {
    try {
      final r = await _dio.get<Object?>('/geo/reverse', queryParameters: {'lat': lat.toStringAsFixed(6), 'lng': lng.toStringAsFixed(6)});
      final m = r.data;
      if (m is! Map || m['label'] == null) return null;
      return GeoSearchResult(label: m['label'] as String, lat: lat, lng: lng);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<GeoSearchResult> resolve(String text, {double? nearLat, double? nearLng}) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/geo/resolve', queryParameters: {'text': text, if (nearLat != null) 'lat': nearLat, if (nearLng != null) 'lng': nearLng});
      final m = r.data!;
      return GeoSearchResult(label: 'From the map link', lat: (m['lat'] as num).toDouble(), lng: (m['lng'] as num).toDouble());
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
