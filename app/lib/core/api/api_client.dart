import 'dart:async';

import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../auth/token_storage.dart';

/// Dio client for the REST/PostgreSQL backend.
///  - Adds Bearer token.
///  - Adds Idempotency-Key to every mutating request (callers may pass their own operation id).
///  - Refreshes the access token ONCE for concurrent 401s (single-flight), then retries.
class ApiClient {
  ApiClient({required String baseUrl, required TokenStorage tokens, required void Function() onSessionExpired})
      : _tokens = tokens,
        _onExpired = onSessionExpired,
        dio = Dio(BaseOptions(
          baseUrl: '$baseUrl/api/v1',
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 20),
          contentType: 'application/json',
        )) {
    dio.interceptors.add(InterceptorsWrapper(onRequest: _onRequest, onError: _onError));
  }

  final Dio dio;
  final TokenStorage _tokens;
  final void Function() _onExpired;
  Completer<bool>? _refreshing;
  static const _uuid = Uuid();

  Future<void> _onRequest(RequestOptions o, RequestInterceptorHandler h) async {
    final token = await _tokens.accessToken;
    if (token != null) o.headers['Authorization'] = 'Bearer $token';
    if (o.method != 'GET' && !o.headers.containsKey('Idempotency-Key')) {
      o.headers['Idempotency-Key'] = _uuid.v4();
    }
    h.next(o);
  }

  Future<void> _onError(DioException e, ErrorInterceptorHandler h) async {
    final isAuthCall = e.requestOptions.path.startsWith('/auth/');
    if (e.response?.statusCode != 401 || isAuthCall || e.requestOptions.extra['retried'] == true) {
      return h.next(e);
    }
    final ok = await _refreshOnce();
    if (!ok) {
      _onExpired();
      return h.next(e);
    }
    final retry = e.requestOptions..extra['retried'] = true;
    retry.headers['Authorization'] = 'Bearer ${await _tokens.accessToken}';
    try {
      h.resolve(await dio.fetch(retry));
    } on DioException catch (err) {
      h.next(err);
    }
  }

  Future<bool> _refreshOnce() {
    if (_refreshing != null) return _refreshing!.future;
    final c = _refreshing = Completer<bool>();
    () async {
      try {
        final rt = await _tokens.refreshToken;
        if (rt == null) return c.complete(false);
        final r = await Dio(BaseOptions(baseUrl: dio.options.baseUrl)).post('/auth/refresh', data: {'refreshToken': rt, 'deviceId': await _tokens.deviceId});
        await _tokens.save(access: r.data['accessToken'] as String, refresh: r.data['refreshToken'] as String);
        c.complete(true);
      } catch (_) {
        await _tokens.clear();
        c.complete(false);
      } finally {
        _refreshing = null;
      }
    }();
    return c.future;
  }
}
