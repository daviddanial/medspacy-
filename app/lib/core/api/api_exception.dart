import 'package:dio/dio.dart';

/// Backend-agnostic failure. Repositories translate transport errors into this, so
/// presentation code never sees Dio (or, later, FirebaseException).
sealed class AppFailure implements Exception {
  const AppFailure(this.message);
  final String message;
}

class NetworkFailure extends AppFailure {
  const NetworkFailure() : super('No connection. Changes will sync when you are back online.');
}

class UnauthorizedFailure extends AppFailure {
  const UnauthorizedFailure() : super('Your session has expired. Please sign in again.');
}

class ForbiddenFailure extends AppFailure {
  const ForbiddenFailure() : super('You do not have permission to do this.');
}

class ConflictFailure extends AppFailure {
  const ConflictFailure(this.code, super.message, {this.details});
  final String code;
  final Object? details;
}

class ValidationFailure extends AppFailure {
  const ValidationFailure(super.message, {this.fields});
  final Map<String, dynamic>? fields;
}

class ServerFailure extends AppFailure {
  const ServerFailure([super.message = 'Something went wrong. Please try again.']);
}

AppFailure mapDioError(Object e) {
  if (e is! DioException) return const ServerFailure();
  if (e.type == DioExceptionType.connectionError || e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.receiveTimeout) {
    return const NetworkFailure();
  }
  final status = e.response?.statusCode ?? 0;
  final body = e.response?.data;
  final err = body is Map ? body['error'] as Map? : null;
  final code = err?['code']?.toString() ?? 'UNKNOWN';
  final msg = err?['message']?.toString() ?? 'Request failed';
  return switch (status) {
    401 => const UnauthorizedFailure(),
    403 => const ForbiddenFailure(),
    409 => ConflictFailure(code, msg, details: err?['details']),
    422 || 400 => ValidationFailure(msg, fields: (err?['details'] as Map?)?.cast<String, dynamic>()),
    _ => const ServerFailure(),
  };
}
