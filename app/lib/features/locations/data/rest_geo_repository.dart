import 'package:dio/dio.dart';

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
    } on DioException {
      return const []; // search is a convenience; the map pin always works offline-first
    }
  }
}
