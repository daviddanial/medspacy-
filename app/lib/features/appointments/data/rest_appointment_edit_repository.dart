import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../domain/appointment_edit.dart';

/// Fix 14 — GET / PATCH / DELETE /appointments/:id.
class RestAppointmentEditRepository implements AppointmentEditRepository {
  RestAppointmentEditRepository(this._dio);
  final Dio _dio;

  @override
  Future<AppointmentDetails> details(String appointmentId) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/appointments/$appointmentId');
      return AppointmentDetails.fromJson(r.data!);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<EditResult> update(String appointmentId, AppointmentPatch patch) async {
    try {
      final r = await _dio.patch<Map<String, dynamic>>('/appointments/$appointmentId', data: patch.toApi());
      final j = r.data!;
      return (number: j['number'] as String, driverReleased: j['driverReleased'] as bool? ?? false, jobNumber: (j['job'] as Map?)?['number'] as String?);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<void> delete(String appointmentId, String reason) async {
    try {
      await _dio.delete<void>('/appointments/$appointmentId', data: {'reason': reason.trim()});
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
