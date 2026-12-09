import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../domain/live_share.dart';

class RestLiveShareRepository implements LiveShareRepository {
  RestLiveShareRepository(this._dio);
  final Dio _dio;

  @override
  Future<LiveShareLink> create({String? vehicleId, String? jobId, ShareLength length = ShareLength.hour1}) async {
    try {
      final r = await _dio.post<Map<String, dynamic>>('/gps/live-shares', data: {
        if (vehicleId != null) 'vehicleId': vehicleId, if (jobId != null) 'jobId': jobId,
        if (length.minutes() != null) 'minutes': length.minutes(), if (length == ShareLength.untilJobEnds) 'untilJobEnds': true,
      });
      return LiveShareLink(id: r.data!['id'] as String, url: r.data!['url'] as String, expiresAt: DateTime.parse(r.data!['expiresAt'] as String));
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<void> stop(String id) async {
    try {
      await _dio.post<void>('/gps/live-shares/$id/revoke');
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
