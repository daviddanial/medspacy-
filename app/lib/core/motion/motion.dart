// Fix 17 — motion: one small set of durations, curves and effects used everywhere, so the app moves
// the same way on the phone and on a computer. Built on flutter_animate.
//
// Rules:
// - Movement explains a change (something appeared, was saved, is loading). Nothing moves for show.
// - Short: 140–420 ms. Nothing repeats forever except a loading skeleton while data loads.
// - "Reduce motion" (Android: Remove animations; iPhone: Reduce Motion) turns every effect off.
// - Numbers (money) are never animated: the value shown is always the real value.
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';

abstract final class Motion {
  static const fast = Duration(milliseconds: 140);
  static const medium = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 420);

  /// Delay between items that appear one after another (a grid of cards).
  static const stagger = Duration(milliseconds: 45);

  /// At most this many items are staggered; later ones appear with the last delay.
  static const maxStaggered = 8;

  static const Curve standard = Curves.easeOutCubic;
  static const Curve emphasized = Curves.easeOutBack;

  /// True when the user asked the phone / computer for less motion.
  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

/// Fades and rises into place once, the first time it is built. [index] staggers items in a group.
class Appear extends StatelessWidget {
  const Appear({super.key, required this.child, this.index = 0, this.rise = 12});
  final Widget child;
  final int index;
  final double rise;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    final delay = Motion.stagger * index.clamp(0, Motion.maxStaggered);
    return child
        .animate()
        .fadeIn(duration: Motion.medium, delay: delay, curve: Motion.standard)
        .moveY(begin: rise, end: 0, duration: Motion.medium, delay: delay, curve: Motion.standard);
  }
}

/// A confirmation mark that pops in (the ✓ after saving).
class PopIn extends StatelessWidget {
  const PopIn({super.key, required this.child, this.delay = Duration.zero});
  final Widget child;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    return child
        .animate()
        .fadeIn(duration: Motion.fast, delay: delay)
        .scale(begin: const Offset(0.5, 0.5), end: const Offset(1, 1), duration: Motion.slow, delay: delay, curve: Motion.emphasized);
  }
}

/// A grey placeholder with a soft shimmer, shown while data loads (instead of a lone spinner).
class Skeleton extends StatelessWidget {
  const Skeleton({super.key, this.width, this.height = 14, this.radius = 6});
  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final box = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(radius)),
    );
    if (Motion.reduced(context)) return box;
    return box.animate(onPlay: (c) => c.repeat()).shimmer(duration: 1200.ms, color: Colors.white.withValues(alpha: 0.55));
  }
}

/// A card-shaped loading placeholder: a title line, a big value line and a small line.
class SkeletonCard extends StatelessWidget {
  const SkeletonCard({super.key, this.height = 112});
  final double height;

  @override
  Widget build(BuildContext context) => Card(
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.all(16),
            // a short card (a row of chips) gets one line; a normal card title / value / note
            child: height < 96
                ? const Align(alignment: Alignment.centerLeft, child: Skeleton(width: 220, height: 16))
                : const Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Skeleton(width: 110),
                    Skeleton(width: 170, height: 24),
                    Skeleton(width: 140, height: 10),
                  ]),
          ),
        ),
      );
}

/// Loading placeholder for a list or a table: [rows] lines shaped like the real rows.
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.rows = 6, this.padding = const EdgeInsets.all(16), this.leading = true});
  final int rows;
  final EdgeInsets padding;
  final bool leading;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading',
        child: Padding(
          padding: padding,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < rows; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(children: [
                  if (leading) ...[const Skeleton(width: 36, height: 36, radius: 18), const SizedBox(width: 14)],
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Skeleton(width: i.isEven ? 220 : 160),
                      const SizedBox(height: 8),
                      Skeleton(width: i.isEven ? 140 : 200, height: 10),
                    ]),
                  ),
                  const SizedBox(width: 14),
                  const Skeleton(width: 80),
                ]),
              ),
          ]),
        ),
      );
}

/// Wraps each item of a list in [Appear] with a growing delay (spacers are left alone).
List<Widget> staggered(List<Widget> items) => [
      for (final (i, w) in items.indexed) w is SizedBox || w is Divider ? w : Appear(index: i, child: w),
    ];
