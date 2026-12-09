import 'package:flutter/material.dart';

import '../api/api_exception.dart';
import '../feedback/feedback.dart';

/// Fix 05 — the ONE way screens show a failed load: an icon, a sentence a person understands and
/// "Try again". Never a raw exception ("DioException [bad response]…", "Instance of 'FIa'").
class FriendlyError extends StatelessWidget {
  const FriendlyError(this.error, {super.key, this.onRetry, this.compact = false});
  final Object error;
  final VoidCallback? onRetry;
  final bool compact;

  static String messageOf(Object e) => switch (e) {
        AppFailure f => f.message,
        _ => 'Something went wrong. Please try again.', // never e.toString(): it leaks internals
      };

  static IconData iconOf(Object e) => switch (e) {
        NetworkFailure() => Icons.wifi_off,
        ForbiddenFailure() || UnauthorizedFailure() => Icons.lock_outline,
        ServerUpdateNeededFailure() => Icons.system_update_alt,
        _ => Icons.error_outline,
      };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final text = Text(messageOf(error), key: const Key('friendly-error'), textAlign: compact ? TextAlign.start : TextAlign.center, style: t.textTheme.bodyMedium);
    final retry = onRetry == null ? null : TextButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Try again'));
    if (compact) {
      return Row(children: [Icon(iconOf(error), color: t.colorScheme.error), const SizedBox(width: 8), Expanded(child: text), if (retry != null) retry]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // Fix 18: the same round badge as the confirmation dialogs (still: an error does not bounce).
        FeedbackBadge(icon: iconOf(error), color: t.colorScheme.error, size: 32),
        const SizedBox(height: 12),
        text,
        if (retry != null) ...[const SizedBox(height: 8), retry],
      ]),
    );
  }
}
