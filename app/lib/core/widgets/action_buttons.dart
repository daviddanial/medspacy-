// Fix 17 — buttons that answer: they press in under the finger, show a spinner while saving, and the
// driver's important steps are a slide (a pocket, a glove or a bump cannot trigger them).
import 'dart:async';

import 'package:action_slider/action_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion/motion.dart';

/// Presses [child] in slightly while a finger / the mouse is down. Taps still go to [child]
/// (a Listener does not take part in the gesture arena), so it wraps any button.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.enabled = true, this.scale = 0.96});
  final Widget child;
  final bool enabled;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return widget.child;
    return Listener(
      onPointerDown: widget.enabled ? (_) => _set(true) : null,
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down && widget.enabled ? widget.scale : 1,
        duration: Motion.fast,
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// The icon of a button that saves: the icon → a spinner while [busy] → a ✓ when [done].
/// The spinner takes the button's own text colour, so it shows on green / red buttons too.
class BusyIcon extends StatelessWidget {
  const BusyIcon({super.key, required this.busy, required this.icon, this.done = false, this.size = 18});
  final bool busy;
  final bool done;
  final Widget icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Widget current = busy
        ? SizedBox.square(key: const ValueKey('busy'), dimension: size, child: CircularProgressIndicator(strokeWidth: 2, color: IconTheme.of(context).color))
        : done
            ? Icon(Icons.check_rounded, key: const ValueKey('done'), size: size + 2)
            : KeyedSubtree(key: const ValueKey('idle'), child: icon);
    return AnimatedSwitcher(
      duration: Motion.reduced(context) ? Duration.zero : Motion.fast,
      transitionBuilder: (child, a) => FadeTransition(opacity: a, child: ScaleTransition(scale: a, child: child)),
      child: current,
    );
  }
}

/// A clickable card that lifts a little under the mouse (computers only — on a phone nothing hovers).
class HoverLift extends StatefulWidget {
  const HoverLift({super.key, required this.child, this.enabled = true, this.radius = 12});
  final Widget child;
  final bool enabled;
  final double radius;

  @override
  State<HoverLift> createState() => _HoverLiftState();
}

class _HoverLiftState extends State<HoverLift> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || Motion.reduced(context)) return widget.child;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.standard,
        transform: Matrix4.translationValues(0, _hover ? -2 : 0, 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          boxShadow: _hover ? const [BoxShadow(color: Color(0x1A0F172A), blurRadius: 18, offset: Offset(0, 8))] : const [],
        ),
        child: widget.child,
      ),
    );
  }
}

/// Slide to confirm. [onConfirm] does the work and returns true when it worked: the knob shows a
/// spinner meanwhile, then ✓ (or ✗ and slides back). A tap only nudges the knob as a hint.
///
/// With a screen reader on it is a normal button (sliding is hard without sight), and it always
/// reads as "Slide to …, button" with a double-tap action.
class SlideToConfirm extends StatefulWidget {
  const SlideToConfirm({
    super.key,
    required this.label,
    required this.onConfirm,
    this.icon = Icons.chevron_right_rounded,
    this.color,
    this.onColor,
    this.enabled = true,
    this.height = 56,
  });
  final String label;
  final Future<bool> Function() onConfirm;
  final IconData icon;
  final Color? color;
  final Color? onColor;
  final bool enabled;
  final double height;

  @override
  State<SlideToConfirm> createState() => _SlideToConfirmState();
}

class _SlideToConfirmState extends State<SlideToConfirm> {
  final _controller = ActionSliderController();
  Timer? _back;
  bool _running = false;

  @override
  void dispose() {
    _back?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run([ActionSliderController? c]) async {
    if (_running || !widget.enabled) return;
    setState(() => _running = true);
    c?.loading();
    HapticFeedback.mediumImpact();
    var ok = false;
    try {
      ok = await widget.onConfirm();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return; // e.g. the card disappeared because the job is now the driver's
    setState(() => _running = false);
    if (c == null) return;
    ok ? c.success() : c.failure();
    // Slide back so it can be used again (a failed accept, a cancelled Start, the next step).
    _back = Timer(Duration(milliseconds: ok ? 900 : 1100), () {
      if (mounted) c.reset();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = widget.color ?? scheme.primary;
    final onColor = widget.onColor ?? scheme.onPrimary;
    final t = Theme.of(context).textTheme;

    if (MediaQuery.maybeAccessibleNavigationOf(context) ?? false) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: Size.fromHeight(widget.height), backgroundColor: color, foregroundColor: onColor),
          onPressed: widget.enabled && !_running ? () => _run() : null,
          icon: BusyIcon(busy: _running, icon: Icon(widget.icon)),
          label: Text(widget.label),
        ),
      );
    }

    final slider = ActionSlider.standard(
      controller: _controller,
      height: widget.height,
      backgroundColor: Color.alphaBlend(color.withValues(alpha: 0.10), scheme.surface),
      toggleColor: color,
      backgroundBorderRadius: BorderRadius.circular(16),
      foregroundBorderRadius: BorderRadius.circular(12),
      boxShadow: const [],
      icon: Icon(widget.icon, color: onColor, size: 28),
      loadingIcon: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: onColor)),
      successIcon: Icon(Icons.check_rounded, color: onColor),
      failureIcon: Icon(Icons.close_rounded, color: onColor),
      action: _run,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(widget.label, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: color)),
        const SizedBox(width: 6),
        Icon(Icons.keyboard_double_arrow_right_rounded, size: 18, color: color.withValues(alpha: 0.55)),
      ]),
    );
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: 'Slide to ${widget.label.toLowerCase()}',
      excludeSemantics: true,
      onTap: widget.enabled ? () => _run(_controller) : null,
      child: Opacity(
        opacity: widget.enabled ? 1 : 0.45,
        child: IgnorePointer(ignoring: !widget.enabled, child: slider),
      ),
    );
  }
}
