import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/offline/outbox.dart';
import '../domain/completion.dart';

class RestCompletionRepository implements CompletionRepository {
  RestCompletionRepository(this._dio, this._outbox);
  final Dio _dio;
  final Outbox _outbox;
  static const _uuid = Uuid();

  @override
  Future<void> submit(String jobId, {required double pinLat, required double pinLng, required bool pinMoved, ({double lat, double lng, double accuracyM, DateTime at, bool isMock})? gpsFix, String? recipientName, String? note}) async {
    await _outbox.enqueue('JOB_COMPLETION', {
      'occurredAt': DateTime.now().toUtc().toIso8601String(),
      'pin': {'lat': pinLat, 'lng': pinLng, 'source': pinMoved ? 'MANUAL_ADJUSTED' : 'GPS_CONFIRMED'},
      'gpsFix': gpsFix == null ? null : {'lat': gpsFix.lat, 'lng': gpsFix.lng, 'accuracyM': gpsFix.accuracyM, 'recordedAt': gpsFix.at.toUtc().toIso8601String(), 'isMock': gpsFix.isMock},
      if (recipientName != null && recipientName.isNotEmpty) 'recipientName': recipientName,
      if (note != null && note.isNotEmpty) 'note': note,
    }, jobId: jobId);
  }

  @override
  Future<List<PendingCompletion>> pending() async {
    try {
      final r = await _dio.get<List<dynamic>>('/completions/pending');
      return r.data!.cast<Map<String, dynamic>>().where((m) => m['completion'] != null).map(PendingCompletion.fromJson).toList();
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<void> confirm(String jobId, {required ConfirmationMethod method, String? notes, String? calledNumber}) async {
    try {
      await _dio.post<void>('/jobs/$jobId/completion/confirm', data: {
        'method': method.toApi(), 'operationId': _uuid.v4(),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        if (calledNumber != null && calledNumber.trim().isNotEmpty) 'calledNumber': calledNumber.trim(),
      });
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<void> reject(String jobId, String reason) async {
    try {
      await _dio.post<void>('/jobs/$jobId/completion/reject', data: {'reason': reason, 'operationId': _uuid.v4()});
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
