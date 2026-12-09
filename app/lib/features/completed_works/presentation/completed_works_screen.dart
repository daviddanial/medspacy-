import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/backend/providers.dart';
import '../../../core/calendar/ethiopian_date.dart';
import '../../moving_jobs/domain/moving_job.dart';
import 'completion_color.dart';
import '../../../core/widgets/friendly_error.dart';
import '../../../core/motion/motion.dart';

final _completedQuery = StateProvider.autoDispose<String>((_) => '');
final completedProvider = FutureProvider.autoDispose<List<CompletedGroup>>((ref) {
  final q = ref.watch(_completedQuery);
  return ref.watch(jobRepositoryProvider).completed(query: q);
});

/// Wireframe 4: completed works grouped by completion date, colour-coded RED / YELLOW / GREEN.
class CompletedWorksScreen extends ConsumerWidget {
  const CompletedWorksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = Localizations.localeOf(context).languageCode;
    final async = ref.watch(completedProvider);
    final now = DateTime.now().toUtc();
    return Scaffold(
      appBar: AppBar(title: Text(locale == 'am' ? 'የተጠናቀቁ ሥራዎች' : 'Completed works')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Customer name', border: OutlineInputBorder()),
            onSubmitted: (v) => ref.read(_completedQuery.notifier).state = v,
          ),
        ),
        Expanded(
          child: async.when(
            loading: () => const SingleChildScrollView(physics: NeverScrollableScrollPhysics(), child: SkeletonList()),
            error: (e, _) => Center(child: FriendlyError(e, onRetry: () => ref.invalidate(completedProvider))),
            data: (groups) => ListView.builder(
              itemCount: groups.length,
              itemBuilder: (context, i) {
                final g = groups[i];
                final et = EthiopianDate.fromGregorian(g.date);
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    color: Theme.of(context).colorScheme.surfaceContainerLow, // theme-derived (Fix 02: no hex in widgets)
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Text('${et.format(locale: locale)}  ·  ${g.date.toIso8601String().substring(0, 10)}  (${g.jobs.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  for (final j in g.jobs) _CompletedTile(job: j, bucket: completionBucket(j.completedAt!, now), locale: locale),
                ]);
              },
            ),
          ),
        ),
      ]),
    );
  }
}

class _CompletedTile extends StatelessWidget {
  const _CompletedTile({required this.job, required this.bucket, required this.locale});
  final MovingJob job;
  final CompletionBucket bucket;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final local = addisLocal(job.completedAt!);
    final supervisor = job.crew.where((c) => c.role == 'SUPERVISOR').map((c) => c.name).firstOrNull;
    final driver = job.crew.where((c) => c.role == 'DRIVER').map((c) => c.name).firstOrNull;
    return Container(
      decoration: BoxDecoration(border: Border(left: BorderSide(color: bucket.color, width: 6), bottom: const BorderSide(color: Color(0x11000000)))),
      child: ListTile(
        title: Text(job.title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text([
          '${job.pickup.address} → ${job.destination.address}',
          'Completed ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}',
          if (supervisor != null) 'Supervisor: $supervisor',
          if (driver != null) 'Driver: $driver',
          if (job.outstanding != null) 'Balance: ${job.outstanding!.format(locale: locale)}',
        ].join('\n')),
        isThreeLine: true,
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          CompletionChip(bucket: bucket, locale: locale),
          IconButton(icon: const Icon(Icons.call, size: 20), onPressed: () => launchUrl(Uri.parse('tel:${job.customerPhone}'))),
        ]),
      ),
    );
  }
}
