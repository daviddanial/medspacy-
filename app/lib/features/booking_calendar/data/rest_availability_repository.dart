import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../domain/availability.dart';

class RestAvailabilityRepository implements AvailabilityRepository {
  RestAvailabilityRepository(this._dio);
  final Dio _dio;

  @override
  Future<Map<DateTime, DayHeat>> month(MonthKey m) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/availability/month',
          queryParameters: {'calendar': m.mode == CalendarMode.ethiopian ? 'ethiopian' : 'gregorian', 'year': m.year, 'month': m.month});
      final days = (r.data!['days'] as List).cast<Map<String, dynamic>>().map(DayHeat.fromJson);
      return {for (final d in days) d.date: d};
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<DayBoard> day(DateTime date) async {
    try {
      final d = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      final r = await _dio.get<Map<String, dynamic>>('/availability/day', queryParameters: {'date': d});
      return DayBoard.fromJson(r.data!);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<void> confirmAppointment(String appointmentId) async {
    try {
      await _dio.post<void>('/appointments/$appointmentId/confirm');
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<void> assignTruck(String appointmentId, String vehicleId) async {
    try {
      await _dio.post<void>('/appointments/$appointmentId/assign-truck', data: {'vehicleId': vehicleId});
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
