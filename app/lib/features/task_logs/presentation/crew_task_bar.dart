import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/providers.dart';
import '../domain/task_log.dart';
import '../../../core/feedback/feedback.dart';

/// My task logs on one job: server logs + what I tapped on this phone (shown at once, synced later).
class TaskLogsController extends StateNotifier<List<TaskLog>> {
  TaskLogsController(this._repo, this.jobId, this.employeeId, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now, super(const []) {
    _load();
  }
  final TaskLogRepository _repo;
  final String jobId, employeeId;
  final DateTime Function() _clock;

  Future<void> _load() async {
    final server = await _repo.mine(jobId, employeeId);
    if (!mounted) return;
    // keep local, not-yet-synced logs; server rows replace nothing they don't know about
    state = [...server, ...state.where((l) => l.pending && l.serverId == null)];
  }

  Future<String?> start(CrewTask task, {DateTime? startedAt}) async {
    final now = _clock();
    final problem = taskTimeProblem(start: startedAt ?? now, now: now);
    if (problem != null) return problem;
    if (state.any((l) => l.isOpen && l.task == task)) return '${task.label()} is already running';
    final op = await _repo.start(jobId, task, startedAt: startedAt);
    state = [...state, TaskLog(task: task, startedAt: startedAt ?? now, startOperationId: op, manual: startedAt != null, pending: true)];
    return null;
  }

  Future<String?> finish(TaskLog log, {DateTime? endedAt}) async {
    final now = _clock();
    final end = endedAt ?? now;
    final problem = taskTimeProblem(start: log.startedAt, end: end, now: now);
    if (problem != null) return problem;
    await _repo.finish(jobId, log, endedAt: end);
    state = [for (final l in state) l.identity == log.identity ? l.finished(end) : l];
    return null;
  }
}

final taskLogsProvider = StateNotifierProvider.autoDispose.family<TaskLogsController, List<TaskLog>, (String, String)>(
  (ref, k) => TaskLogsController(ref.watch(taskLogRepositoryProvider), k.$1, k.$2),
);

/// Fix 05 (D) — "Task times (optional)" on the crew's job card. Collapsed by default so it never
/// gets in the way; the job can be finished without a single entry.
class CrewTaskBar extends ConsumerWidget {
  const CrewTaskBar({super.key, required this.jobId, required this.employeeId});
  final String jobId, employeeId;

  String _hm(DateTime d) {
    final l = d.toLocal();
    return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  Future<DateTime?> _pickTime(BuildContext context, String help) async {
    final now = DateTime.now();
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(now), helpText: help);
    if (t == null) return null;
    return DateTime(now.year, now.month, now.day, t.hour, t.minute);
  }

  /// "Now" or "Pick the time" — returns (confirmed, time or null = now).
  Future<(bool, DateTime?)> _when(BuildContext context, String title, String pickLabel) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(title, style: Theme.of(c).textTheme.titleMedium)),
          ListTile(key: const Key('task-now'), leading: const Icon(Icons.touch_app), title: const Text('Now'), onTap: () => Navigator.pop(c, 'now')),
          ListTile(key: const Key('task-pick'), leading: const Icon(Icons.schedule), title: Text(pickLabel), onTap: () => Navigator.pop(c, 'pick')),
        ]),
      ),
    );
    if (choice == null || !context.mounted) return (false, null);
    if (choice == 'now') return (true, null);
    final t = await _pickTime(context, pickLabel);
    return (t != null, t);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (jobId, employeeId);
    final logs = ref.watch(taskLogsProvider(key));
    final ctl = ref.read(taskLogsProvider(key).notifier);
    final open = logs.where((l) => l.isOpen).toList();
    final done = logs.where((l) => !l.isOpen).toList();
    final now = DateTime.now();
    final t = Theme.of(context).textTheme;

    void report(String? problem) {
      if (problem != null && context.mounted) context.feedback.showError(problem);
    }

    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        key: const Key('crew-task-bar'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        leading: const Icon(Icons.timer_outlined),
        title: const Text('Task times (optional)'),
        subtitle: Text(open.isEmpty ? 'Record when you started a task' : open.map((l) => '${l.task.label()} since ${_hm(l.startedAt)}').join(' · '), maxLines: 2),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final l in open)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(l.task.icon()),
              title: Text('${l.task.label()} · since ${_hm(l.startedAt)}'),
              subtitle: Text(formatDuration(l.duration(now))),
              trailing: FilledButton.tonal(
                key: Key('finish-${l.task.name}'),
                onPressed: () async {
                  final (ok, at) = await _when(context, 'Finish ${l.task.label().toLowerCase()}', 'Pick the time I finished');
                  if (ok) report(await ctl.finish(l, endedAt: at));
                },
                child: const Text('Finish'),
              ),
            ),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final task in CrewTask.values.where((x) => !open.any((l) => l.task == x)))
              ActionChip(
                key: Key('start-${task.name}'),
                avatar: Icon(task.icon(), size: 18),
                label: Text(task.label()),
                onPressed: () async {
                  final (ok, at) = await _when(context, 'Start ${task.label().toLowerCase()}', 'I started earlier — pick the time');
                  if (ok) report(await ctl.start(task, startedAt: at));
                },
              ),
          ]),
          if (done.isNotEmpty) const SizedBox(height: 8),
          for (final l in done)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Icon(l.task.icon(), size: 16),
                const SizedBox(width: 6),
                Expanded(child: Text('${l.task.label()} ${_hm(l.startedAt)}–${_hm(l.endedAt!)} · ${formatDuration(l.duration(now))}', style: t.bodySmall)),
                if (l.pending) const Tooltip(message: 'Will sync when online', child: Icon(Icons.cloud_upload_outlined, size: 16)),
              ]),
            ),
          const SizedBox(height: 4),
          Text('Optional — the job can be finished without it.', style: t.bodySmall?.copyWith(color: Colors.black54)),
        ],
      ),
    );
  }
}
