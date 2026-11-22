import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/token_storage.dart';
import '../domain/session.dart';

class RestAuthRepository implements AuthRepository {
  RestAuthRepository(this._dio, this._tokens);
  final Dio _dio;
  final TokenStorage _tokens;

  Future<String> _deviceId() async {
    final existing = await _tokens.deviceId;
    if (existing != null) return existing;
    final id = const Uuid().v4();
    await _tokens.saveDeviceId(id);
    return id;
  }

  @override
  Future<UserSession> login(String username, String password) async {
    try {
      final r = await _dio.post<Map<String, dynamic>>('/auth/login', data: {'username': username.trim(), 'password': password, 'deviceId': await _deviceId()});
      await _tokens.save(access: r.data!['accessToken'] as String, refresh: r.data!['refreshToken'] as String);
      return _session((r.data!['user'] as Map).cast<String, dynamic>());
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<UserSession?> restore() async {
    final rt = await _tokens.refreshToken;
    if (rt == null) return null;
    try {
      final r = await _dio.post<Map<String, dynamic>>('/auth/refresh', data: {'refreshToken': rt, 'deviceId': await _deviceId()});
      await _tokens.save(access: r.data!['accessToken'] as String, refresh: r.data!['refreshToken'] as String);
      return _session((r.data!['user'] as Map).cast<String, dynamic>());
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) await _tokens.clear();
      return null; // offline: the router sends field users to cached jobs (see app_router.dart)
    }
  }

  @override
  Future<void> logout() async {
    final rt = await _tokens.refreshToken;
    if (rt != null) {
      try {
        await _dio.post<void>('/auth/logout', data: {'refreshToken': rt});
      } catch (_) {/* best effort */}
    }
    await _tokens.clear();
  }

  static UserSession _session(Map<String, dynamic> u) => UserSession(
        userId: u['id'] as String,
        employeeId: u['employeeId'] as String?,
        fullName: u['fullName'] as String,
        role: AppRole.values.byName((u['role'] as String).toLowerCase()),
        permissions: (u['permissions'] as List).cast<String>().toSet(),
        locale: (u['preferredLocale'] as String?) ?? 'am',
        calendar: (u['preferredCalendar'] as String?) ?? 'ethiopian',
        mustChangePassword: (u['mustChangePassword'] as bool?) ?? false,
      );
}
