import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/backend/providers.dart';
import '../../../core/widgets/friendly_error.dart';

class AccountRow {
  const AccountRow({required this.id, required this.username, required this.fullName, required this.phone, required this.roleCode, required this.isActive});
  final String id;
  final String username;
  final String fullName;
  final String? phone;
  final String roleCode;
  final bool isActive;

  factory AccountRow.fromJson(Map<String, dynamic> j) => AccountRow(
        id: j['id'] as String,
        username: j['username'] as String,
        fullName: (j['fullName'] as String?) ?? (j['username'] as String),
        phone: j['phone'] as String?,
        roleCode: (j['roleCode'] as String?) ?? 'UNKNOWN',
        isActive: (j['isActive'] as bool?) ?? false,
      );
}

final accountsProvider = FutureProvider.autoDispose<List<AccountRow>>((ref) async {
  final r = await ref.watch(apiClientProvider).dio.get<List<dynamic>>('/users');
  return r.data!.cast<Map<String, dynamic>>().map(AccountRow.fromJson).toList();
});

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  Future<void> _logout(WidgetRef ref) async {
    await ref.read(authRepositoryProvider).logout();
    ref.read(sessionProvider.notifier).state = null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(accountsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Accounts'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Account menu',
            onSelected: (v) { if (v == 'logout') _logout(ref); },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'logout', child: ListTile(leading: Icon(Icons.logout), title: Text('Sign out'))),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showDialog<void>(context: context, builder: (_) => const _CreateAccountDialog()),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('New account'),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(accountsProvider.future),
        child: rows.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(children: [Padding(padding: const EdgeInsets.all(24), child: FriendlyError(e, onRetry: () => ref.invalidate(accountsProvider)))]),
          data: (list) => ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            itemCount: list.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final a = list[i];
              return ListTile(
                leading: CircleAvatar(child: Text(a.fullName.isEmpty ? '?' : a.fullName[0].toUpperCase())),
                title: Text(a.fullName),
                subtitle: Text('${a.username}  ·  ${a.phone ?? 'no phone'}\n${a.roleCode}${a.isActive ? '' : '  ·  INACTIVE'}'),
                isThreeLine: true,
                trailing: Chip(label: Text(a.roleCode)),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _CreateAccountDialog extends ConsumerStatefulWidget {
  const _CreateAccountDialog();

  @override
  ConsumerState<_CreateAccountDialog> createState() => _CreateAccountDialogState();
}

class _CreateAccountDialogState extends ConsumerState<_CreateAccountDialog> {
  final _form = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _fullName = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  String _role = 'DRIVER';
  bool _busy = false;
  String? _error;

  static const _roles = ['ADMIN', 'SUPERVISOR', 'DRIVER', 'PACKER', 'ACCOUNTANT', 'DISPATCHER'];

  @override
  void dispose() {
    _username.dispose();
    _fullName.dispose();
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiClientProvider).dio.post<void>('/users', data: {
        'username': _username.text.trim(),
        'fullName': _fullName.text.trim(),
        'phone': _phone.text.trim(),
        'password': _password.text,
        'roleCode': _role,
      });
      ref.invalidate(accountsProvider);
      if (mounted) Navigator.of(context).pop();
    } on AppFailure catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create account'),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(controller: _username, decoration: const InputDecoration(labelText: 'Username'), validator: (v) => (v ?? '').trim().length < 3 ? 'At least 3 characters' : null),
            TextFormField(controller: _fullName, decoration: const InputDecoration(labelText: 'Full name'), validator: (v) => (v ?? '').trim().length < 2 ? 'Required' : null),
            TextFormField(controller: _phone, decoration: const InputDecoration(labelText: 'Phone (+251...)'), validator: (v) => (v ?? '').trim().length < 7 ? 'Required' : null),
            TextFormField(controller: _password, obscureText: true, decoration: const InputDecoration(labelText: 'Password (min 12)'), validator: (v) => (v ?? '').length < 12 ? 'At least 12 characters' : null),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _role,
              decoration: const InputDecoration(labelText: 'Role'),
              items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
              onChanged: (v) => setState(() => _role = v ?? _role),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _submit, child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Create')),
      ],
    );
  }
}
