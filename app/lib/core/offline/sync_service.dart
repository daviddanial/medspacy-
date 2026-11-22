import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';

import 'outbox.dart';

/// Flushes the outbox in order whenever connectivity returns (and every 30 s while online).
/// Backend-agnostic contract: a Firebase implementation would replace only [SyncTransport].
abstract interface class SyncTransport {
  /// Returns per-operation results: APPLIED | DUPLICATE | CONFLICT | REJECTED.
  Future<List<({String operationId, String status, String? message})>> push(List<OutboxOp> ops);
}

class RestSyncTransport implements SyncTransport {
  RestSyncTransport(this._dio, this._deviceId);
  final Dio _dio;
  final String _deviceId;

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
  SyncService(this._outbox, this._transport);
  final Outbox _outbox;
  final SyncTransport _transport;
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
      while (true) {
        final batch = await _outbox.pending(limit: 50);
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

  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
  }
}
