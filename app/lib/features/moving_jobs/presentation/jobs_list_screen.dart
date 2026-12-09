import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/providers.dart';
import '../../../core/widgets/dual_date_text.dart';
import '../domain/moving_job.dart';
import '../../../core/widgets/friendly_error.dart';

final _jobsListProvider = FutureProvider.autoDispose.family<List<MovingJob>, String>((ref, key) {
  final filters = Uri.splitQueryString(key);
  return ref.watch(jobRepositoryProvider).list(filters);
});

/// Opened from a dashboard counter with the counter's own filter => same rows as the number shown.
class JobsListScreen extends ConsumerWidget {
  const JobsListScreen({super.key, required this.filters, required this.title});
  final Map<String, String> filters;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = Uri(queryParameters: filters).query;
    final jobs = ref.watch(_jobsListProvider(key));
    return Scaffold(
      appBar: AppBar(title: Text(jobs.hasValue ? '$title (${jobs.value!.length})' : title)),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(_jobsListProvider(key).future),
        child: jobs.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(children: [FriendlyError(e, onRetry: () => ref.invalidate(_jobsListProvider(key)))]),
          data: (list) => list.isEmpty
              ? ListView(children: const [Padding(padding: EdgeInsets.all(24), child: Text('No jobs.'))])
              : ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final j = list[i];
                    final driver = j.crew.where((c) => c.role == 'DRIVER').map((c) => c.name).firstOrNull;
                    return ListTile(
                      title: Text(j.title),
                      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        DualDateText(j.scheduledStart),
                        Text('${j.status.labelEn()}${driver != null ? ' · $driver' : ''}${j.vehicleLabel != null ? ' · ${j.vehicleLabel}' : ''}'),
                      ]),
                      isThreeLine: true,
                    );
                  },
                ),
        ),
      ),
    );
  }
}
