import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/backend/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/dual_date_text.dart';
import '../../authentication/domain/session.dart';
import '../../moving_jobs/domain/moving_job.dart';
import '../domain/driver_offer.dart';
import 'driver_home_screen.dart' show myJobsProvider;
import '../../../core/widgets/action_buttons.dart';
import '../../../core/motion/motion.dart';
import '../../../core/feedback/feedback.dart';

/// Fix 13 — open bookings for THIS driver: every open booking (all drivers see them) plus the ones he
/// accepted that wait for the office to confirm. Only drivers take bookings.
final driverOffersProvider = FutureProvider.autoDispose<List<DriverOffer>>((ref) async {
  if (ref.watch(sessionProvider)?.role != AppRole.driver) return const [];
  return ref.watch(driverOfferRepositoryProvider).offers();
});

class OffersSection extends StatelessWidget {
  const OffersSection({super.key, required this.offers});
  final List<DriverOffer> offers;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final open = offers.where((o) => !o.mine).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
        child: Row(key: const Key('offers-header'), children: [
          const Icon(Icons.campaign_outlined, size: 22),
          const SizedBox(width: 8),
          Expanded(child: Text(open > 0 ? "Today's bookings ($open)" : 'Accepted bookings', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
        ]),
      ),
      if (open > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          // Fix 14: a booking reaches the drivers on its day, once the office confirmed it
          child: Text('Confirmed moves for today, sent to all drivers. The first driver who accepts gets it. Other days come on their day.', style: t.bodySmall),
        ),
      // Fix 17: a new booking slides in (keyed by its number, so only new ones move)
      for (final (i, o) in offers.indexed) Padding(key: ValueKey(o.number), padding: const EdgeInsets.only(bottom: 12), child: Appear(index: i, child: OfferCard(offer: o))),
      const Divider(height: 24),
    ]);
  }
}

class OfferCard extends ConsumerStatefulWidget {
  const OfferCard({super.key, required this.offer});
  final DriverOffer offer;
  @override
  ConsumerState<OfferCard> createState() => _OfferCardState();
}

class _OfferCardState extends ConsumerState<OfferCard> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final o = widget.offer;
    final t = Theme.of(context).textTheme;
    final brand = context.brand;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: Key('offer-${o.number}'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: o.mine ? brand.income : scheme.primary, width: 1.5)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${o.number} · ${o.customer}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          DualDateText(o.start),
          const Divider(),
          _line(Icons.trip_origin, o.pickup),
          _line(Icons.flag, o.destination),
          if (o.vehicle != null) _line(Icons.local_shipping_outlined, o.vehicle!),
          if (!o.confirmed)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(key: Key('not-confirmed-${o.number}'), children: [
                Icon(Icons.hourglass_top, size: 18, color: brand.accent),
                const SizedBox(width: 6),
                Expanded(child: Text('Not confirmed by the customer yet', style: t.bodySmall?.copyWith(fontWeight: FontWeight.w600))),
              ]),
            ),
          const SizedBox(height: 10),
          if (o.mine)
            Container(
              key: Key('accepted-${o.number}'),
              padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
              decoration: BoxDecoration(color: brand.income.withValues(alpha: .12), borderRadius: BorderRadius.circular(8)),
              child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.check_circle, size: 18, color: brand.income),
                  const SizedBox(width: 6),
                  Flexible(child: Text('You accepted it. It becomes your job when the office confirms it.', style: t.bodySmall?.copyWith(fontWeight: FontWeight.w600))),
                ]),
                TextButton(key: Key('give-back-${o.number}'), onPressed: _busy ? null : _giveBack, child: const Text('Give back')),
              ]),
            )
          else if (o.clash != null)
            Row(key: Key('clash-${o.number}'), children: [
              Icon(Icons.event_busy, size: 18, color: scheme.error),
              const SizedBox(width: 6),
              Expanded(child: Text('You already have ${o.clash} at this time', style: t.bodySmall?.copyWith(color: scheme.error, fontWeight: FontWeight.w600))),
            ])
          else
            // Fix 17: slide to accept — the slide is the confirmation (no extra dialog), and a pocket
            // or a bump in the truck cannot accept a move by accident
            SlideToConfirm(key: Key('accept-${o.number}'), label: 'Accept', onConfirm: _accept),
        ]),
      ),
    );
  }

  Widget _line(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [Icon(icon, size: 18), const SizedBox(width: 6), Expanded(child: Text(text))]),
      );

  /// True when the move is now the driver's (the card then leaves the list).
  Future<bool> _accept() async {
    final o = widget.offer;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await ref.read(driverOfferRepositoryProvider).accept(o);
      messenger.showSuccess(r.isJob ? '${o.number} is yours — ${r.jobNumber ?? 'it'} is in My jobs' : '${o.number} is yours. The office will confirm it.');
      return true;
    } on AppFailure catch (e) {
      // e.g. "Another driver already accepted APT-000019" — the list refreshes and it disappears
      messenger.showError(e);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
      ref.invalidate(driverOffersProvider);
      ref.invalidate(myJobsProvider);
    }
  }

  Future<void> _giveBack() async {
    setState(() => _busy = true);
    await giveBack(context, ref, kind: 'appointment', id: widget.offer.id, number: widget.offer.number);
    if (mounted) setState(() => _busy = false);
  }
}

/// Fix 13 — the "Give back" button on a job card that is not started yet.
Future<void> giveBackJob(BuildContext context, WidgetRef ref, MovingJob job) =>
    giveBack(context, ref, kind: 'job', id: job.id, number: job.number);

Future<void> giveBack(BuildContext context, WidgetRef ref, {required String kind, required String id, required String number}) async {
  final ok = await confirmAction(
    context,
    title: 'Give $number back?',
    message: 'It will be offered to all drivers again. Only do this if you cannot do this move.',
    kind: ConfirmKind.warning,
    icon: Icons.undo_rounded,
    cancelLabel: 'Keep it',
    confirmLabel: 'Give back',
    confirmKey: const Key('give-back-ok'),
  );
  if (!ok || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await withProgress(context, 'Giving $number back…', () => ref.read(driverOfferRepositoryProvider).giveBack(kind: kind, id: id));
    messenger.showSuccess('$number was given back. All drivers can take it now.');
  } on AppFailure catch (e) {
    messenger.showError(e);
  } finally {
    ref.invalidate(driverOffersProvider);
    ref.invalidate(myJobsProvider);
  }
}

/// Shown only when the new-bookings list itself fails (the driver's jobs still show).
class OffersError extends StatelessWidget {
  const OffersError(this.error, {super.key});
  final Object error;
  @override
  Widget build(BuildContext context) => Padding(
        key: const Key('offers-error'),
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text('New bookings could not be loaded: ${error is AppFailure ? (error as AppFailure).message : 'try again'}',
            style: Theme.of(context).textTheme.bodySmall),
      );
}
