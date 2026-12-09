import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../domain/booking.dart';

class RestBookingRepository implements BookingRepository {
  RestBookingRepository(this._dio);
  final Dio _dio;

  @override
  Future<List<CustomerLite>> searchCustomers(String query) async {
    try {
      final r = await _dio.get<List<dynamic>>('/customers', queryParameters: {if (query.trim().isNotEmpty) 'q': query.trim()});
      return r.data!.cast<Map<String, dynamic>>().map(CustomerLite.fromJson).toList();
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<CustomerLite> createCustomer({required String name, required String phone, required CustomerType type}) async {
    try {
      final r = await _dio.post<Map<String, dynamic>>('/customers', data: {'fullName': name.trim(), 'primaryPhone': phone, 'customerType': type.name.toUpperCase()});
      return CustomerLite.fromJson(r.data!);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<CreatedBooking> create(BookingDraft draft) async {
    try {
      final r = await _dio.post<Map<String, dynamic>>('/appointments', data: draft.toApi());
      return CreatedBooking(id: r.data!['id'] as String, number: r.data!['number'] as String);
    } catch (e) {
      throw mapDioError(e);
    }
  }
}
