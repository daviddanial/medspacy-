import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/backend/providers.dart';
import '../../../core/config/branding.dart';
import '../../../l10n/app_localizations.dart';
import '../../../core/widgets/action_buttons.dart';
import '../../../core/motion/motion.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await ref.read(authRepositoryProvider).login(_user.text, _pass.text);
      ref.read(sessionProvider.notifier).state = s; // router redirects by role
    } on AppFailure catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(children: [
                Branding.placeholder.logo(size: 96),
                const SizedBox(height: 12),
                Text(Branding.placeholder.companyName, style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                TextField(controller: _user, decoration: InputDecoration(labelText: l.username, border: const OutlineInputBorder()), textInputAction: TextInputAction.next),
                const SizedBox(height: 12),
                TextField(controller: _pass, obscureText: true, decoration: InputDecoration(labelText: l.password, border: const OutlineInputBorder()), onSubmitted: (_) => _submit()),
                if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  // Fix 17: presses in; the label turns into a small spinner (the full-size one was cramped)
                  child: Pressable(
                    enabled: !_busy,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: AnimatedSwitcher(
                        duration: Motion.fast,
                        child: _busy
                            ? const SizedBox.square(key: ValueKey('busy'), dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                            : Text(l.login, key: const ValueKey('idle')),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
