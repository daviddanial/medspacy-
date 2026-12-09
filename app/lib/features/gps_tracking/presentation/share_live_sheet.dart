import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/backend/providers.dart';
import '../../../core/widgets/friendly_error.dart';
import '../domain/live_share.dart';
import '../../../core/feedback/feedback.dart';

/// Opens the "Share live location" sheet for a truck (office) or a job (driver).
Future<void> showShareLiveSheet(BuildContext context, {String? vehicleId, String? jobId, required String title}) =>
    showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (_) => ShareLiveSheet(vehicleId: vehicleId, jobId: jobId, title: title));

/// Fix 08 — like Telegram's live location: choose how long → get a link → send it in Telegram / SMS
/// or copy it. Whoever opens it sees the truck move on a map. "Stop sharing" ends it at once.
class ShareLiveSheet extends ConsumerStatefulWidget {
  const ShareLiveSheet({super.key, this.vehicleId, this.jobId, required this.title, this.launch});
  final String? vehicleId, jobId;
  final String title;
  final Future<bool> Function(Uri uri)? launch; // tests

  @override
  ConsumerState<ShareLiveSheet> createState() => _ShareLiveSheetState();
}

class _ShareLiveSheetState extends ConsumerState<ShareLiveSheet> {
  late ShareLength _length = widget.jobId != null ? ShareLength.untilJobEnds : ShareLength.hour1;
  LiveShareLink? _link;
  bool _busy = false;
  String? _error;

  Future<void> _create() async {
    setState(() { _busy = true; _error = null; });
    try {
      final l = await ref.read(liveShareRepositoryProvider).create(vehicleId: widget.vehicleId, jobId: widget.jobId, length: _length);
      if (mounted) setState(() => _link = l);
    } catch (e) {
      if (mounted) setState(() => _error = FriendlyError.messageOf(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(Uri u, {bool inApp = false}) async {
    final launch = widget.launch ?? (Uri x) => launchUrl(x, mode: inApp ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication);
    if (!await launch(u) && mounted) context.feedback.showWarning('Could not open the app — the link is copied instead');
  }

  String get _text => 'Follow ${widget.title} live:';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final l = _link;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Share live location', style: t.titleLarge),
          Text(widget.title, style: t.bodyMedium),
          const SizedBox(height: 12),
          if (l == null) ...[
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final s in ShareLength.values)
                if (s != ShareLength.untilJobEnds || widget.jobId != null)
                  ChoiceChip(key: Key('len-${s.name}'), label: Text(s.label()), selected: _length == s, onSelected: (_) => setState(() => _length = s)),
            ]),
            const SizedBox(height: 8),
            Text('Anyone with the link sees the truck move on a map — like a Telegram live location. They do not see customer details.', style: t.bodySmall),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 12),
            FilledButton.icon(key: const Key('create-share'), onPressed: _busy ? null : _create, icon: const Icon(Icons.share_location), label: const Text('Create link')),
          ] else ...[
            SelectableText(l.url, key: const Key('share-url'), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            Text('Ends ${TimeOfDay.fromDateTime(l.expiresAt.toLocal()).format(context)}${_length == ShareLength.untilJobEnds ? ' or when the job is finished' : ''}', style: t.bodySmall),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              // Fix 10: see the same live page here, without sending it to anyone
              FilledButton.tonalIcon(key: const Key('share-open'), onPressed: () => _open(Uri.parse(l.url), inApp: true), icon: const Icon(Icons.map_outlined), label: const Text('Open map')),
              FilledButton.icon(key: const Key('share-telegram'), onPressed: () => _open(telegramShareUri(l.url, _text)), icon: const Icon(Icons.send), label: const Text('Telegram')),
              OutlinedButton.icon(onPressed: () => _open(smsUri(l.url, _text)), icon: const Icon(Icons.sms_outlined), label: const Text('SMS')),
              OutlinedButton.icon(
                key: const Key('share-copy'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: l.url));
                  if (context.mounted) context.feedback.showSuccess('Link copied');
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copy'),
              ),
            ]),
            const SizedBox(height: 8),
            TextButton.icon(
              key: const Key('share-stop'),
              onPressed: () async {
                await ref.read(liveShareRepositoryProvider).stop(l.id);
                if (context.mounted) Navigator.of(context).maybePop();
              },
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('Stop sharing'),
            ),
          ],
        ]),
      ),
    );
  }
}
