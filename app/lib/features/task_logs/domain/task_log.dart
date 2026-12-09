import 'package:flutter/material.dart';

/// Fix 05 (D) — OPTIONAL crew task times. A packer may tap "Packing — started now" or pick the
/// time they started; nothing in the job workflow waits for it.
enum CrewTask { packing, loading, unloading, unpacking, assembly, other }

extension CrewTaskX on CrewTask {
  String toApi() => name.toUpperCase();
  String label() => switch (this) {
        CrewTask.packing => 'Packing', CrewTask.loading => 'Loading', CrewTask.unloading => 'Unloading',
        CrewTask.unpacking => 'Unpacking', CrewTask.assembly => 'Assembly', CrewTask.other => 'Other work',
      };
  IconData icon() => switch (this) {
        CrewTask.packing => Icons.inventory_2_outlined, CrewTask.loading => Icons.upload_outlined, CrewTask.unloading => Icons.download_outlined,
        CrewTask.unpacking => Icons.unarchive_outlined, CrewTask.assembly => Icons.handyman_outlined, CrewTask.other => Icons.more_horiz,
      };
  static CrewTask fromApi(String s) => CrewTask.values.firstWhere((t) => t.toApi() == s, orElse: () => CrewTask.other);
}

class TaskLog {
  const TaskLog({required this.task, required this.startedAt, this.serverId, this.startOperationId, this.endedAt, this.manual = false, this.pending = false});
  final String? serverId; // known once synced
  final String? startOperationId; // known for logs started on this phone (works offline)
  final CrewTask task;
  final DateTime startedAt;
  final DateTime? endedAt;
  final bool manual; // the start time was picked, not tapped
  final bool pending; // waiting in the outbox

  bool get isOpen => endedAt == null;
  String get identity => serverId ?? startOperationId!;
  Duration duration(DateTime now) => (endedAt ?? now).difference(startedAt);
  TaskLog finished(DateTime at) => TaskLog(task: task, startedAt: startedAt, serverId: serverId, startOperationId: startOperationId, endedAt: at, manual: manual, pending: true);

  factory TaskLog.fromJson(Map<String, dynamic> j) => TaskLog(
        serverId: j['id'] as String,
        task: CrewTaskX.fromApi(j['task'] as String),
        startedAt: DateTime.parse(j['startedAt'] as String),
        endedAt: j['endedAt'] == null ? null : DateTime.parse(j['endedAt'] as String),
        manual: j['source'] == 'MANUAL',
      );
}

/// "45 min", "1 h 30 min"
String formatDuration(Duration d) {
  final m = d.inMinutes < 0 ? 0 : d.inMinutes;
  if (m < 60) return '$m min';
  return m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60} min';
}

/// Null when OK. The server checks the same (and the job's day window).
String? taskTimeProblem({required DateTime start, DateTime? end, required DateTime now}) {
  if (start.isAfter(now.add(const Duration(minutes: 5)))) return 'That start time is in the future';
  if (end != null && end.isBefore(start)) return 'The finish time is before the start time';
  if (end != null && end.isAfter(now.add(const Duration(minutes: 5)))) return 'That finish time is in the future';
  return null;
}

abstract interface class TaskLogRepository {
  /// My logs on this job (empty when the server is older or offline — the feature is optional).
  Future<List<TaskLog>> mine(String jobId, String employeeId);
  /// Queued in the outbox; returns the operation id (used to finish it, even before it synced).
  Future<String> start(String jobId, CrewTask task, {DateTime? startedAt});
  Future<void> finish(String jobId, TaskLog log, {DateTime? endedAt});
}
