import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/backend/providers.dart';
import '../../../core/geo/geo.dart';
import '../domain/completion.dart';
import '../../../core/widgets/friendly_error.dart';
import '../../../core/widgets/action_buttons.dart';
import '../../../core/feedback/feedback.dart';

final pendingCompletionsProvider = FutureProvider.autoDispose<List<PendingCompletion>>((ref) => ref.watch(completionRepositoryProvider).pending());

/// DISPATCHER — queue of driver-submitted completions (oldest first).
class CompletionQueueScreen extends ConsumerWidget {
  const CompletionQueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(pendingCompletionsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Awaiting confirmation')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(pendingCompletionsProvider.future),
        child: q.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(children: [FriendlyError(e, onRetry: () => ref.invalidate(pendingCompletionsProvider))]),
          data: (items) => items.isEmpty
              ? ListView(children: const [Padding(padding: EdgeInsets.all(24), child: Text('Nothing to confirm.'))])
              : ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final c = items[i];
                    return ListTile(
                      leading: Icon(c.flags.isEmpty ? Icons.verified_outlined : Icons.warning_amber, color: c.flags.isEmpty ? Colors.green : Colors.orange),
                      title: Text('${c.jobNumber} — ${c.customerName}'),
                      subtitle: Text([
                        if (c.driverName != null) 'Driver: ${c.driverName}',
                        if (c.distanceToDestinationM != null) '${formatDistance(c.distanceToDestinationM!.toDouble())} from destination',
                        if (c.waitingMinutes != null) 'waiting ${c.waitingMinutes} min',
                      ].join(' · ')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ConfirmCompletionScreen(item: c)));
                        if (done == true) ref.invalidate(pendingCompletionsProvider);
                      },
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// DISPATCHER — review one completion on the map and confirm HOW it was verified (or reject).
class ConfirmCompletionScreen extends ConsumerStatefulWidget {
  const ConfirmCompletionScreen({super.key, required this.item});
  final PendingCompletion item;

  @override
  ConsumerState<ConfirmCompletionScreen> createState() => _ConfirmCompletionScreenState();
}

class _ConfirmCompletionScreenState extends ConsumerState<ConfirmCompletionScreen> {
  ConfirmationMethod? _method;
  final _notes = TextEditingController();
  final _called = TextEditingController();
  bool _busy = false;
  String? _serverError;

  @override
  void dispose() {
    _notes.dispose();
    _called.dispose();
    super.dispose();
  }

  String? get _problem => confirmationProblem(flags: widget.item.flags, method: _method, notes: _notes.text, calledNumber: _called.text, hasPhotos: widget.item.photoCount > 0);

  Future<void> _call(String? number, ConfirmationMethod method) async {
    if (number == null) return;
    setState(() {
      _method = method;
      _called.text = number;
    });
    await launchUrl(Uri.parse('tel:$number'));
  }

  Future<void> _confirm() async {
    setState(() {
      _busy = true;
      _serverError = null;
    });
    try {
      await ref.read(completionRepositoryProvider).confirm(widget.item.jobId, method: _method!, notes: _notes.text, calledNumber: _called.text);
      if (mounted) Navigator.of(context).pop(true);
    } on AppFailure catch (e) {
      setState(() => _serverError = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject() async {
    final reason = TextEditingController();
    // Fix 18: "Reject" stays off until the reason is long enough. Before, pressing it with a short
    // reason closed the dialog and nothing happened, and a failed send was not shown at all.
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setState) => ConfirmDialog(
          title: 'Send back to driver?',
          kind: ConfirmKind.warning,
          icon: Icons.assignment_return_outlined,
          confirmLabel: 'Reject',
          confirmKey: const Key('reject-ok'),
          canConfirm: reason.text.trim().length >= 5,
          body: TextField(
            key: const Key('reject-reason'),
            controller: reason,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Reason (the driver sees this)', helperText: 'At least 5 letters', border: OutlineInputBorder()),
            maxLines: 2,
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await withProgress(context, 'Sending back to the driver…', () => ref.read(completionRepositoryProvider).reject(widget.item.jobId, reason.text.trim()));
      messenger.showSuccess('${widget.item.jobNumber} was sent back to the driver');
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      messenger.showError(e is AppFailure ? e : mapDioError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.item;
    final pin = LatLng(c.pinLat, c.pinLng);
    final dest = c.destLat != null && c.destLng != null ? LatLng(c.destLat!, c.destLng!) : null;
    final gps = c.gpsLat != null && c.gpsLng != null ? LatLng(c.gpsLat!, c.gpsLng!) : null;
    final allowedNoNote = methodsWithoutNote(c.flags);
    return Scaffold(
      appBar: AppBar(title: Text('Confirm ${c.jobNumber}')),
      body: ListView(children: [
        SizedBox(
          height: 260,
          child: FlutterMap(
            options: MapOptions(initialCameraFit: dest == null ? null : CameraFit.coordinates(coordinates: [pin, dest, if (gps != null) gps], padding: const EdgeInsets.all(40)), initialCenter: pin, initialZoom: 16),
            children: [
              TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.example.logistics'),
              if (dest != null) CircleLayer(circles: [CircleMarker(point: dest, radius: c.destRadiusM.toDouble(), useRadiusInMeter: true, color: Colors.green.withValues(alpha: 0.15), borderColor: Colors.green, borderStrokeWidth: 2)]),
              if (dest != null) PolylineLayer(polylines: [Polyline(points: [pin, dest], color: Colors.black45, strokeWidth: 2)]),
              MarkerLayer(markers: [
                if (dest != null) Marker(point: dest, child: const Icon(Icons.flag, color: Colors.green, size: 30)),
                if (gps != null) Marker(point: gps, child: const Icon(Icons.my_location, color: Colors.blue, size: 18)),
                Marker(point: pin, child: const Icon(Icons.location_on, color: Colors.red, size: 34)),
              ]),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${c.customerName} · ${c.destAddress ?? 'destination not pinned'}', style: Theme.of(context).textTheme.titleMedium),
            if (c.distanceToDestinationM != null) Text('Driver pin: ${formatDistance(c.distanceToDestinationM!.toDouble())} from the destination'),
            if (c.recipientName?.isNotEmpty == true) Text('Received by: ${c.recipientName}'),
            if (c.note?.isNotEmpty == true) Text('Driver note: ${c.note}'),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (c.flags.isEmpty) const Chip(avatar: Icon(Icons.check, size: 16, color: Colors.green), label: Text('Location matches')),
              for (final f in c.flags) Chip(avatar: const Icon(Icons.warning_amber, size: 16, color: Colors.orange), label: Text(flagText[f] ?? f)),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: () => _call(c.customerPhone, ConfirmationMethod.phoneCallCustomer), icon: const Icon(Icons.call), label: const Text('Call customer'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(onPressed: c.driverPhone == null ? null : () => _call(c.driverPhone, ConfirmationMethod.phoneCallDriver), icon: const Icon(Icons.call), label: const Text('Call driver'))),
            ]),
            const Divider(height: 24),
            Text('How did you verify the completion?', style: Theme.of(context).textTheme.titleSmall),
            RadioGroup<ConfirmationMethod>(
              groupValue: _method,
              onChanged: (v) => setState(() => _method = v),
              child: Column(children: [
                for (final m in ConfirmationMethod.values)
                  RadioListTile<ConfirmationMethod>(
                    value: m, dense: true,
                    enabled: !(m == ConfirmationMethod.mapLocationMatch && c.flags.isNotEmpty),
                    title: Text(m.label()),
                    subtitle: allowedNoNote.contains(m) ? null : const Text('needs a note'),
                  ),
              ]),
            ),
            if (_method?.isPhoneCall == true)
              TextField(controller: _called, keyboardType: TextInputType.phone, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Number you called', border: OutlineInputBorder(), isDense: true)),
            const SizedBox(height: 8),
            TextField(controller: _notes, maxLines: 2, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Notes (what was confirmed)', border: OutlineInputBorder(), isDense: true)),
            if ((_serverError ?? (_method != null ? _problem : null)) != null)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text(_serverError ?? _problem!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 12),
            Row(children: [
              OutlinedButton(onPressed: _busy ? null : _reject, child: const Text('Reject')),
              const Spacer(),
              Pressable(enabled: !_busy, child: FilledButton.icon(key: const Key('confirmButton'), onPressed: _busy || _problem != null ? null : _confirm, icon: BusyIcon(busy: _busy, icon: const Icon(Icons.verified)), label: const Text('Confirm completed'))),
            ]),
          ]),
        ),
      ]),
    );
  }
}
