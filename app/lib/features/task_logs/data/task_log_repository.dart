import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../../core/offline/outbox.dart';
import '../domain/task_log.dart';

/// Reads with REST, writes through the offline outbox (sync op TASK_LOG), like the completion flow.
class RestTaskLogRepository implements TaskLogRepository {
  RestTaskLogRepository(this._dio, this._outbox);
  final Dio _dio;
  final Outbox _outbox;
  static const _uuid = Uuid();

  @override
  Future<List<TaskLog>> mine(String jobId, String employeeId) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/jobs/$jobId/tasks');
      return (r.data!['logs'] as List).cast<Map<String, dynamic>>().where((l) => l['employeeId'] == employeeId).map(TaskLog.fromJson).toList();
    } catch (_) {
      return const []; // optional feature: never an error on the job card
    }
  }

  @override
  Future<String> start(String jobId, CrewTask task, {DateTime? startedAt}) => _outbox.enqueue('TASK_LOG', {
        'action': 'start',
        'task': task.toApi(),
        if (startedAt != null) 'startedAt': startedAt.toUtc().toIso8601String(),
      }, jobId: jobId, operationId: _uuid.v4());

  @override
  Future<void> finish(String jobId, TaskLog log, {DateTime? endedAt}) async {
    await _outbox.enqueue('TASK_LOG', {
      'action': 'finish',
      if (log.serverId != null) 'logId': log.serverId else 'startOperationId': log.startOperationId,
      'endedAt': (endedAt ?? DateTime.now()).toUtc().toIso8601String(), // the moment of the tap, even if it syncs later
    }, jobId: jobId);
  }
}
