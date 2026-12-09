// Fix 18 — feedback: ONE way to ask before a risky action, show that something is working, say
// that it worked and say that it failed. Same look on the phone and on a computer.
//
// Rules:
// - Confirm only what is hard to undo or affects other people (delete, give back, log out, share
//   location, book despite warnings). Saving a form is never confirmed: the Save button is enough.
// - The confirm button says what will happen ("Delete", "Give back"), never just "OK" or "Yes".
//   Dangerous actions are red. "Cancel" / "Keep it" is always on the left and always safe.
// - Loading: the button that was pressed shows it (Fix 17 BusyIcon / slider). When nothing on the
//   screen can show it (after a dialog closed), [withProgress] shows a small "Deleting…" box, but
//   only if the work takes longer than a moment (no flash for fast answers).
// - Success: short, green, says what happened ("APT-000019 deleted"). Goes away by itself.
// - Error: red, says what to do in plain words (never an exception text), stays longer and has a
//   close button. A newer message replaces an older one at once (no queue of stale messages).
// - Colours here carry MEANING, so they are fixed for every company (white-label rule 5).
import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/friendly_error.dart';

enum Tone {
  success(Color(0xFF2E7D32), Icons.check_circle_rounded, 'Done', Duration(seconds: 3)),
  error(Color(0xFFC62828), Icons.error_rounded, 'Problem', Duration(seconds: 7)),
  warning(Color(0xFF8D5A00), Icons.warning_rounded, 'Please note', Duration(seconds: 6)),
  info(Color(0xFF303030), Icons.info_rounded, 'Note', Duration(seconds: 4));

  const Tone(this.color, this.icon, this.label, this.duration);

  /// Background of the message. White text on it has at least 5:1 contrast.
  final Color color;
  final IconData icon;

  /// Read by screen readers before the message ("Problem: Could not save").
  final String label;
  final Duration duration;
}

/// The message bar for [tone]. Use [FeedbackMessenger] instead of building it yourself.
SnackBar feedbackBar(BuildContext context, String message, Tone tone) {
  final width = MediaQuery.maybeSizeOf(context)?.width ?? 0;
  const onColor = Colors.white;
  return SnackBar(
    key: Key('feedback-${tone.name}'),
    behavior: SnackBarBehavior.floating,
    // On a computer the message is a card at the bottom, not a strip across the whole screen.
    width: width >= 600 ? 480 : null,
    backgroundColor: tone.color,
    duration: tone.duration,
    showCloseIcon: tone == Tone.error || tone == Tone.warning,
    closeIconColor: onColor,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    content: Row(children: [
      Icon(tone.icon, color: onColor, semanticLabel: tone.label),
      const SizedBox(width: 12),
      Expanded(child: Text(message, style: const TextStyle(color: onColor, fontWeight: FontWeight.w500))),
    ]),
  );
}

/// `ScaffoldMessenger.of(context).showSuccess('Booking APT-000019 created')`.
/// Keep the messenger in a variable before an `await` (the screen may close meanwhile).
extension FeedbackMessenger on ScaffoldMessengerState {
  void showFeedback(String message, Tone tone) {
    removeCurrentSnackBar(); // the newest message counts; never queue behind an old one
    showSnackBar(feedbackBar(context, message, tone));
  }

  void showSuccess(String message) => showFeedback(message, Tone.success);
  void showWarning(String message) => showFeedback(message, Tone.warning);
  void showInfo(String message) => showFeedback(message, Tone.info);

  /// [error] is a sentence or a caught error (shown with FriendlyError's plain words).
  void showError(Object error) => showFeedback(error is String ? error : FriendlyError.messageOf(error), Tone.error);
}

/// `context.feedback.showError(e)`: the same, from a widget's context.
extension FeedbackContext on BuildContext {
  ScaffoldMessengerState get feedback => ScaffoldMessenger.of(this);
}

/// How serious the confirmed action is: the colour of the badge and of the confirm button.
enum ConfirmKind { normal, warning, danger }

/// The one confirmation dialog: a round icon, a question as the title, what will happen, then
/// "Cancel" and a button that names the action. [body] replaces [message] when the dialog needs
/// input (a reason, a switch); [canConfirm] keeps the button off until that input is valid.
class ConfirmDialog extends StatelessWidget {
  const ConfirmDialog({
    super.key,
    required this.title,
    required this.confirmLabel,
    this.message,
    this.body,
    this.cancelLabel = 'Cancel',
    this.kind = ConfirmKind.normal,
    this.icon,
    this.confirmKey,
    this.canConfirm = true,
  }) : assert(message != null || body != null);

  final String title, confirmLabel, cancelLabel;
  final String? message;
  final Widget? body;
  final ConfirmKind kind;
  final IconData? icon;
  final Key? confirmKey;
  final bool canConfirm;

  static Color colorOf(BuildContext context, ConfirmKind kind) => switch (kind) {
        ConfirmKind.normal => Theme.of(context).colorScheme.primary,
        ConfirmKind.warning => Tone.warning.color,
        ConfirmKind.danger => Theme.of(context).colorScheme.error,
      };

  @override
  Widget build(BuildContext context) {
    final color = colorOf(context, kind);
    final cs = Theme.of(context).colorScheme;
    final glyph = icon ??
        switch (kind) {
          ConfirmKind.normal => Icons.help_outline_rounded,
          ConfirmKind.warning => Icons.warning_amber_rounded,
          ConfirmKind.danger => Icons.delete_outline_rounded,
        };
    return AlertDialog(
      key: const Key('confirm-dialog'),
      icon: FeedbackBadge(icon: glyph, color: color),
      title: Text(title, textAlign: TextAlign.center),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: body ?? Text(message!, textAlign: TextAlign.center),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton(key: const Key('confirm-cancel'), onPressed: () => Navigator.pop(context, false), child: Text(cancelLabel)),
        FilledButton(
          key: confirmKey ?? const Key('confirm-ok'),
          style: kind == ConfirmKind.normal ? null : FilledButton.styleFrom(backgroundColor: color, foregroundColor: kind == ConfirmKind.danger ? cs.onError : Colors.white),
          onPressed: canConfirm ? () => Navigator.pop(context, true) : null,
          child: Text(confirmLabel),
        ),
      ],
    );
  }
}

/// Asks with [ConfirmDialog]; true only when the person pressed the confirm button.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String? message,
  Widget? body,
  String cancelLabel = 'Cancel',
  ConfirmKind kind = ConfirmKind.normal,
  IconData? icon,
  Key? confirmKey,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => ConfirmDialog(
      title: title,
      message: message,
      body: body,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      kind: kind,
      icon: icon,
      confirmKey: confirmKey,
    ),
  );
  return ok == true;
}

/// A round, softly tinted icon: the head of a confirmation, an error or an empty screen.
class FeedbackBadge extends StatelessWidget {
  const FeedbackBadge({super.key, required this.icon, required this.color, this.size = 28});
  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.all(size * 0.45),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), shape: BoxShape.circle),
        child: Icon(icon, color: color, size: size),
      );
}

/// Runs [task]; if it takes longer than [after], shows a small box with a spinner and [label]
/// ("Deleting APT-000019…") that cannot be closed until the work is done. Errors pass through.
Future<T> withProgress<T>(BuildContext context, String label, Future<T> Function() task, {Duration after = const Duration(milliseconds: 300)}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var finished = false;
  Route<void>? route;
  final timer = Timer(after, () {
    if (finished || !navigator.mounted) return;
    route = DialogRoute<void>(context: navigator.context, barrierDismissible: false, builder: (_) => ProgressDialog(label: label));
    navigator.push(route!);
  });
  try {
    return await task();
  } finally {
    finished = true;
    timer.cancel();
    final r = route;
    if (r != null && r.isActive) navigator.removeRoute(r);
  }
}

/// The box shown by [withProgress].
class ProgressDialog extends StatelessWidget {
  const ProgressDialog({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: Dialog(
          key: const Key('progress-dialog'),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
                const SizedBox(width: 16),
                Flexible(child: Text(label, style: Theme.of(context).textTheme.bodyLarge)),
              ]),
            ),
          ),
        ),
      );
}
