import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../backend/providers.dart';
import '../offline/outbox.dart';
import '../web/screen_wake.dart';
import '../feedback/feedback.dart';

/// Fix 09 — every home screen (driver "My jobs" and the office dashboard) has an account menu with
/// the user's name and role, "Changes waiting to sync" and **Log out** (the driver screen had none).
class AccountMenuButton extends ConsumerWidget {
  const AccountMenuButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final pending = ref.watch(pendingSyncCountProvider).valueOrNull ?? 0;
    return PopupMenuButton<String>(
      key: const Key('account-menu'),
      tooltip: 'Account',
      icon: Badge(isLabelVisible: pending > 0, label: Text('$pending'), child: const Icon(Icons.account_circle_outlined)),
      onSelected: (v) {
        if (v == 'accounts') context.push('/accounts');
        if (v == 'sync') showSyncDetails(context);
        if (v == 'logout') logOut(context, ref);
      },
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          enabled: false,
          child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.person_outline), title: Text(s?.fullName ?? ''), subtitle: Text(s?.role.name.toUpperCase() ?? '')),
        ),
        const PopupMenuDivider(),
        if (s?.can('users.manage') == true)
          const PopupMenuItem<String>(value: 'accounts', child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.manage_accounts), title: Text('Accounts'))),
        PopupMenuItem<String>(value: 'sync', child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.cloud_sync_outlined), title: Text(pending == 0 ? 'Everything is synced' : '$pending waiting to sync'))),
        const PopupMenuItem<String>(key: Key('logout'), value: 'logout', child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.logout), title: Text('Log out'))),
      ],
    );
  }
}

/// Logs out after a warning when changes have not reached the server yet. Fix 11:
///  - queued items stay on the phone and are sent when THE SAME user logs in again (never under
///    another user's name: one phone may be used by the driver and then by the admin);
///  - if this phone is sharing a truck's location, the driver chooses: keep sharing until the job is
///    finished (default: the office keeps seeing the truck) or stop it now.
Future<void> logOut(BuildContext context, WidgetRef ref) async {
  final pending = ref.read(pendingSyncCountProvider).valueOrNull ?? 0;
  final sharing = ref.read(activeTrackingProvider).valueOrNull;
  var keepSharing = true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => ConfirmDialog(
        title: 'Log out?',
        icon: Icons.logout_rounded,
        confirmLabel: 'Log out',
        confirmKey: const Key('confirm-logout'),
        body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(pending == 0
              ? 'You will need your username and password to log in again.'
              : '$pending change(s) have not been sent yet. They stay on this phone and are sent when you log in again with internet. Another person logging in on this phone does not send them.'),
          if (sharing != null) ...[
            const SizedBox(height: 12),
            SwitchListTile(
              key: const Key('keep-sharing'),
              contentPadding: EdgeInsets.zero,
              value: keepSharing,
              onChanged: (v) => setState(() => keepSharing = v),
              title: Text('Keep sharing the truck location until ${sharing.jobNumber.isEmpty ? 'the job' : sharing.jobNumber} is finished'),
              subtitle: Text(keepSharing
                  ? (locationNeedsOpenScreen ? 'Works only while this web app stays open on the screen.' : 'The office still sees the truck. The notification stays on.')
                  : 'Sharing stops now. The office will see "Running without GPS".'),
            ),
          ],
        ]),
      ),
    ),
  );
  if (ok != true) return;
  if (sharing != null && !keepSharing) {
    try {
      await ref.read(apiClientProvider).dio.post<void>('/gps/sessions/${sharing.sessionId}/stop', data: {'reason': 'DRIVER_STOPPED'});
    } catch (_) {/* offline: the phone stops anyway; the office sees no new position */}
    await ref.read(locationTrackingProvider).stop();
  }
  try {
    await ref.read(authRepositoryProvider).logout(); // revokes the refresh token + clears stored tokens
  } catch (_) {/* offline: tokens are cleared locally anyway */}
  ref.read(sessionProvider.notifier).state = null; // the router sends the user to /login
}

/// "1 change waiting to sync" — tap to see WHAT is waiting and why (a stuck item usually means the
/// server is older than the app, or the office changed the job meanwhile).
Future<void> showSyncDetails(BuildContext context) => showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (_) => const SyncDetailsSheet());

class SyncDetailsSheet extends ConsumerStatefulWidget {
  const SyncDetailsSheet({super.key});
  @override
  ConsumerState<SyncDetailsSheet> createState() => _SyncDetailsSheetState();
}

class _SyncDetailsSheetState extends ConsumerState<SyncDetailsSheet> {
  late Future<(List<OutboxOp>, List<OutboxOp>)> _items = _load();

  Future<(List<OutboxOp>, List<OutboxOp>)> _load() async {
    final o = ref.read(outboxProvider);
    return (await o.pending(), await o.needsAttention());
  }

  static String _what(OutboxOp op) => switch (op.type) {
        'JOB_STATUS' => 'Job step',
        'JOB_COMPLETION' => 'Finish job',
        'TASK_LOG' => 'Task time',
        'EXPENSE' => 'Expense',
        'GPS_BATCH' => 'Truck location',
        _ => op.type,
      };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final me = ref.watch(sessionProvider)?.userId;
    return SafeArea(
      child: FutureBuilder(
        future: _items,
        builder: (context, snap) {
          final (pending, failed) = snap.data ?? (const <OutboxOp>[], const <OutboxOp>[]);
          return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            Text('Waiting to sync', style: t.titleLarge),
            Text('Saved on this phone. They are sent automatically when there is internet.', style: t.bodySmall),
            const SizedBox(height: 8),
            if (pending.isEmpty && failed.isEmpty) const ListTile(leading: Icon(Icons.cloud_done_outlined), title: Text('Everything is synced')),
            for (final op in pending)
              ListTile(
                dense: true,
                leading: const Icon(Icons.schedule),
                title: Text(_what(op)),
                subtitle: Text([
                  op.createdAt.toLocal().toString().substring(0, 16),
                  'tries ${op.attempts}',
                  // Fix 11: say who will send it
                  if (op.viaToken) 'sent even when logged out'
                  else if (op.userId != null && op.userId != me) 'waiting for ${op.userName ?? 'its user'} to log in on this phone',
                  if (op.lastError != null) op.lastError!,
                ].join(' · ')),
              ),
            if (failed.isNotEmpty) ...[
              const Divider(),
              Text('Not accepted by the server', style: t.titleSmall),
              for (final op in failed)
                ListTile(
                  dense: true,
                  leading: Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
                  title: Text(_what(op)),
                  subtitle: Text(op.lastError ?? op.state.name),
                  trailing: TextButton(
                    onPressed: () async {
                      await ref.read(outboxProvider).retry(op.id);
                      setState(() => _items = _load());
                    },
                    child: const Text('Retry'),
                  ),
                ),
              Text('If it keeps failing, the server may be older than this app — tell the office.', style: t.bodySmall),
            ],
          ]);
        },
      ),
    );
  }
}
