import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';

import 'outbox.dart';

/// Flushes the outbox in order whenever connectivity returns (and every 30 s while online).
/// Backend-agnostic contract: a Firebase implementation would replace only [SyncTransport].
abstract interface class SyncTransport {
  /// Returns per-operation results: APPLIED | DUPLICATE | CONFLICT | REJECTED.
  Future<List<({String operationId, String status, String? message})>> push(List<OutboxOp> ops);

  /// Fix 11: one GPS batch with the session's upload token → APPLIED | ENDED (sharing is over for
  /// that session: drop the points) | REJECTED. Throws [DioException] when offline.
  Future<String> pushGps(OutboxOp op, String uploadToken);
}

class RestSyncTransport implements SyncTransport {
  RestSyncTransport(this._dio, this._deviceId)
      // a client WITHOUT the login interceptor: the GPS upload must carry the tracking token only
      : _plain = Dio(BaseOptions(baseUrl: _dio.options.baseUrl, connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 20), contentType: 'application/json'));
  final Dio _dio;
  final Dio _plain;
  final String _deviceId;

  @override
  Future<String> pushGps(OutboxOp op, String uploadToken) async {
    try {
      await _plain.post<Map<String, dynamic>>('/gps/track', data: {'points': op.payload['points']}, options: Options(headers: {'Authorization': 'Tracking $uploadToken'}));
      return 'APPLIED';
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 410) return 'ENDED';
      if (code == 400 || code == 422) return 'REJECTED';
      rethrow; // offline / server down / rate limited: try again later
    }
  }

  @override
  Future<List<({String operationId, String status, String? message})>> push(List<OutboxOp> ops) async {
    final r = await _dio.post<Map<String, dynamic>>('/sync/push', data: {'deviceId': _deviceId, 'operations': ops.map((o) => o.toSyncJson()).toList()});
    return (r.data!['results'] as List)
        .cast<Map<String, dynamic>>()
        .map((m) => (operationId: m['operationId'] as String, status: m['status'] as String, message: m['message'] as String?))
        .toList();
  }
}

class SyncService {
  SyncService(this._outbox, this._transport, {Future<String?> Function(String sessionId)? tokenFor, Future<void> Function(String sessionId)? onSharingEnded})
      : _tokenFor = tokenFor ?? ((_) async => null),
        _onEnded = onSharingEnded ?? ((_) async {});
  final Outbox _outbox;
  final SyncTransport _transport;
  final Future<String?> Function(String sessionId) _tokenFor;
  final Future<void> Function(String sessionId) _onEnded;
  StreamSubscription<List<ConnectivityResult>>? _sub;
  Timer? _timer;
  bool _running = false;

  void start() {
    _sub = Connectivity().onConnectivityChanged.listen((r) {
      if (!r.contains(ConnectivityResult.none)) unawaited(flush());
    });
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => unawaited(flush()));
  }

  Future<void> flush() async {
    if (_running) return;
    _running = true;
    try {
      await _flushGps();
      // Fix 11: items saved by a user are sent only with THAT user's login (nothing when logged out).
      final me = _outbox.owner?.id;
      while (me != null) {
        final batch = await _outbox.pendingFor(me, limit: 50);
        if (batch.isEmpty) break;
        final results = await _transport.push(batch);
        for (final r in results) {
          switch (r.status) {
            case 'APPLIED' || 'DUPLICATE':
              await _outbox.markDone(r.operationId);
            case 'CONFLICT':
              await _outbox.markFailed(r.operationId, OutboxState.conflict, r.message ?? 'Conflict');
            default:
              await _outbox.markFailed(r.operationId, OutboxState.rejected, r.message ?? 'Rejected');
          }
        }
        if (results.length < batch.length) break; // server truncated; try again later
      }
    } on DioException {
      // Offline or server down: keep everything queued, retry later.
    } finally {
      _running = false;
    }
  }

  /// Fix 11: truck positions go with the GPS session's token, so they arrive while the driver is
  /// logged out or someone else is logged in on the phone.
  Future<void> _flushGps() async {
    final ended = <String>{};
    for (final op in await _outbox.pendingGps(limit: 100)) {
      final sid = op.sessionId;
      final token = sid == null ? null : await _tokenFor(sid);
      if (sid == null || token == null || ended.contains(sid)) {
        await _outbox.markDone(op.id); // no token any more: the points can never be accepted
        continue;
      }
      switch (await _transport.pushGps(op, token)) {
        case 'APPLIED':
          await _outbox.markDone(op.id);
        case 'ENDED':
          ended.add(sid);
          await _outbox.markDone(op.id);
          await _onEnded(sid); // the job was finished/cancelled: stop sharing on this phone
        default:
          await _outbox.markFailed(op.id, OutboxState.rejected, 'Location points refused');
      }
    }
  }

  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
  }
}
