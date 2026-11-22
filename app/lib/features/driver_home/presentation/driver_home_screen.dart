import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/backend/providers.dart';
import '../../../core/gps/location_tracking_service.dart';
import '../../../core/widgets/dual_date_text.dart';
import '../../../l10n/app_localizations.dart';
import '../../moving_jobs/domain/job_status.dart';
import '../../moving_jobs/domain/moving_job.dart';
import '../../completion/presentation/finish_job_screen.dart';

final myJobsProvider = FutureProvider.autoDispose<List<MovingJob>>((ref) => ref.watch(jobRepositoryProvider).myJobs());

/// Simplified home for drivers / crew: assigned jobs, one big "next step" button, navigation,
/// call customer, GPS status and sync status. No money, no other employees' data.
class DriverHomeScreen extends ConsumerWidget {
  const DriverHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final jobs = ref.watch(myJobsProvider);
    final pending = ref.watch(pendingSyncCountProvider).valueOrNull ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.myJobs),
        actions: [
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await ref.read(authRepositoryProvider).logout();
              ref.read(sessionProvider.notifier).state = null;
            },
          ),
        ],
      ),
      body: Column(children: [
        if (pending > 0)
          MaterialBanner(content: Text(l.pendingSync(pending)), leading: const Icon(Icons.cloud_upload_outlined), actions: const [SizedBox.shrink()]),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.refresh(myJobsProvider.future),
            child: jobs.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text('$e'))]),
              data: (list) => ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: list.length,
                separatorBuilder: (_, __) => const SizedBox(height: 12),
                itemBuilder: (_, i) => _JobCard(job: list[i]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _JobCard extends ConsumerWidget {
  const _JobCard({required this.job});
  final MovingJob job;

  Future<void> _accept(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(apiClientProvider).dio.post<void>('/jobs/${job.id}/accept');
      ref.invalidate(myJobsProvider);
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${job.number} accepted')));
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _advance(BuildContext context, WidgetRef ref) async {
    final next = job.status.nextFieldStep;
    if (next == null) return;
    if (next == JobStatus.completed) {
      final sent = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => FinishJobScreen(job: job)));
      if (sent == true) {
        await ref.read(locationTrackingProvider).stop();
        ref.invalidate(myJobsProvider);
      }
      return;
    }
    final l = AppLocalizations.of(context);
    final tracking = ref.read(locationTrackingProvider);

    if (next == JobStatus.teamEnRoute) {
      // Explicit notice BEFORE tracking starts (no silent tracking).
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(l.startJob),
          content: Text(l.trackingNotice),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('OK'))],
        ),
      );
      if (ok != true) return;
      final perm = await tracking.ensurePermissions();
      if (perm == TrackingStatus.permissionDenied || perm == TrackingStatus.serviceDisabled) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Location is required to start the job. Enable GPS and allow location.')));
        return;
      }
      final r = await ref.read(apiClientProvider).dio.post<Map<String, dynamic>>('/gps/sessions', data: {'jobId': job.id, 'consentAt': DateTime.now().toUtc().toIso8601String()});
      await tracking.start(sessionId: r.data!['id'] as String);
    }

    Position? pos;
    try {
      pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(timeLimit: Duration(seconds: 8)));
    } catch (_) {/* status change must not be blocked by a missing fix */}
    await ref.read(jobRepositoryProvider).updateStatus(job, next, lat: pos?.latitude, lng: pos?.longitude);
    if (next == JobStatus.completed) await tracking.stop();
    ref.invalidate(myJobsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = job.status.nextFieldStep;
    final needsAccept = job.myAssignmentStatus == 'ASSIGNED';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(job.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          DualDateText(job.scheduledStart),
          const Divider(),
          _place(Icons.trip_origin, job.pickup),
          _place(Icons.flag, job.destination),
          if (job.vehicleLabel != null) Text('🚚 ${job.vehicleLabel}'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            Chip(label: Text(job.status.labelEn())),
            if (job.myAssignmentStatus == 'CONFIRMED') const Chip(avatar: Icon(Icons.check, size: 18), label: Text('Accepted')),
          ]),
          Row(children: [
            IconButton.filledTonal(icon: const Icon(Icons.call), onPressed: () => launchUrl(Uri.parse('tel:${job.customerPhone}'))),
            const SizedBox(width: 8),
            IconButton.filledTonal(icon: const Icon(Icons.navigation), onPressed: () => _navigate(job.status.index < JobStatus.inTransit.index ? job.pickup : job.destination)),
            const Spacer(),
            if (needsAccept)
              FilledButton.icon(
                icon: const Icon(Icons.task_alt),
                label: const Text('Accept job'),
                onPressed: () => _accept(context, ref),
              )
            else if (next != null)
              FilledButton.icon(
                icon: const Icon(Icons.arrow_forward),
                label: Text(next == JobStatus.completed ? 'Finish job' : next.labelEn()),
                onPressed: () => _advance(context, ref),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _place(IconData icon, Place p) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [Icon(icon, size: 18), const SizedBox(width: 6), Expanded(child: Text(p.address + (p.floor != null ? ' · floor ${p.floor}${p.hasElevator ? ' (lift)' : ''}' : '')))]),
      );

  Future<void> _navigate(Place p) async {
    final uri = p.lat != null
        ? Uri.parse('google.navigation:q=${p.lat},${p.lng}')
        : Uri.parse('https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(p.address)}');
    if (!await launchUrl(uri)) await launchUrl(Uri.parse('geo:0,0?q=${Uri.encodeComponent(p.address)}'));
  }
}
