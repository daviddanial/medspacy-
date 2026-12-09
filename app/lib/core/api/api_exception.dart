import 'package:dio/dio.dart';

/// Backend-agnostic failure. Repositories translate transport errors into this, so
/// presentation code never sees Dio (or, later, FirebaseException).
sealed class AppFailure implements Exception {
  const AppFailure(this.message);
  final String message;

  /// Fix 05: `Text('$e')` used to print "Instance of 'FIa'" in release builds. A failure is always
  /// shown as its human message — and screens should use FriendlyError, not raw text.
  @override
  String toString() => message;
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

/// A record that does not exist (or that this user may not see).
class NotFoundFailure extends AppFailure {
  const NotFoundFailure([super.message = 'Not found. It may have been removed.']);
}

/// Fix 05: the app called an endpoint the server does not have — the server is older than the app.
/// (Seen in v1.6: the Ledger called /ledger/* on a server without Fix 02's endpoints → raw 404.)
class ServerUpdateNeededFailure extends AppFailure {
  const ServerUpdateNeededFailure([this.path]) : super('This screen needs the latest server update (v1.7). Please ask your administrator to update the server.');
  final String? path;
}

class ServerFailure extends AppFailure {
  const ServerFailure([super.message = 'Something went wrong. Please try again.']);
}

AppFailure mapDioError(Object e) {
  if (e is AppFailure) return e;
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
    // Our API always answers JSON. A 404 without our error body (Express's HTML "Cannot GET") or with
    // ROUTE_NOT_FOUND means the endpoint itself is missing on this server.
    404 when err == null || code == 'ROUTE_NOT_FOUND' => ServerUpdateNeededFailure(e.requestOptions.path),
    404 => NotFoundFailure(msg),
    409 => ConflictFailure(code, msg, details: err?['details']),
    422 || 400 => ValidationFailure(msg, fields: (err?['details'] as Map?)?.cast<String, dynamic>()),
    _ => const ServerFailure(),
  };
}
