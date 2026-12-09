import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/backend/providers.dart';
import '../../../core/calendar/ethiopian_date.dart';
import '../domain/availability.dart';
import 'appointment_day_card.dart';
import 'heat_month_grid.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/widgets/friendly_error.dart';
import '../../appointments/presentation/edit_booking_screen.dart' show deleteBooking;
import '../../../core/feedback/feedback.dart';

final monthHeatProvider = FutureProvider.autoDispose.family<Map<DateTime, DayHeat>, MonthKey>((ref, m) {
  ref.keepAlive(); // months are cheap; keep the ones already seen for instant back/forward
  return ref.watch(availabilityRepositoryProvider).month(m);
});
final dayBoardProvider = FutureProvider.autoDispose.family<DayBoard, DateTime>((ref, d) => ref.watch(availabilityRepositoryProvider).day(d));
final calendarModeProvider = StateProvider<CalendarMode>((_) => CalendarMode.ethiopian);

typedef BookSlot = void Function(BuildContext context, VehicleDay vehicle, DateTime date, SlotPart part);
typedef OpenBooking = void Function(BuildContext context, BookedSlot booking);
typedef OpenAppointment = void Function(BuildContext context, DayAppointment appointment);

/// Fix 03 — ONE screen: month heat map on top, the selected day's trucks × morning/afternoon below.
/// No navigation needed to answer "is Thursday morning free?".
class FleetCalendarScreen extends ConsumerStatefulWidget {
  const FleetCalendarScreen({super.key, this.today, this.onBook, this.onOpenBooking, this.onOpenAppointment, this.onOpenJob});
  final DateTime? today; // injectable for tests (UTC midnight of the Addis date)
  final BookSlot? onBook;
  final OpenBooking? onOpenBooking;
  /// Fix 06: wire to your appointment details / job details screens.
  final OpenAppointment? onOpenAppointment, onOpenJob;

  @override
  ConsumerState<FleetCalendarScreen> createState() => _FleetCalendarScreenState();
}

class _FleetCalendarScreenState extends ConsumerState<FleetCalendarScreen> {
  late final DateTime _today;
  late MonthKey _month;
  late DateTime _selected;

  @override
  void initState() {
    super.initState();
    final now = (widget.today ?? addisLocal(DateTime.now()));
    _today = DateTime.utc(now.year, now.month, now.day);
    _selected = _today;
    _month = MonthKey.containing(_today, ref.read(calendarModeProvider));
  }

  void _go(MonthKey m) {
    setState(() => _month = m);
    // Prefetch neighbours so swiping feels instant.
    ref.read(monthHeatProvider(m.next()).future).ignore();
    ref.read(monthHeatProvider(m.previous()).future).ignore();
  }

  void _toggleMode() {
    final mode = _month.mode == CalendarMode.ethiopian ? CalendarMode.gregorian : CalendarMode.ethiopian;
    ref.read(calendarModeProvider.notifier).state = mode;
    _go(MonthKey.containing(_selected, mode));
  }

  void _book(BuildContext context, VehicleDay v, DateTime d, SlotPart p) {
    final f = widget.onBook;
    if (f != null) return f(context, v, d, p);
    final ds = d.toIso8601String().substring(0, 10);
    context.push('/appointments/new?vehicleId=${v.vehicleId}&date=$ds&parts=${p.toApi()}');
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final heat = ref.watch(monthHeatProvider(_month));
    final other = _month.mode == CalendarMode.ethiopian ? 'GC' : 'ET';
    final days = _month.days();
    final subtitle = _month.mode == CalendarMode.ethiopian
        ? '${days.first.day}/${days.first.month} – ${days.last.day}/${days.last.month}/${days.last.year}'
        : '${EthiopianDate.fromGregorian(days.first).format(locale: locale)} – ${EthiopianDate.fromGregorian(days.last).format(locale: locale)}';
    return Scaffold(
      appBar: AppBar(title: const Text('Bookings'), actions: [
        TextButton(key: const Key('mode-toggle'), onPressed: _toggleMode, child: Text(other)),
        IconButton(tooltip: 'Today', icon: const Icon(Icons.today), onPressed: () {
          setState(() => _selected = _today);
          _go(MonthKey.containing(_today, _month.mode));
        }),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/appointments/new?date=${_selected.toIso8601String().substring(0, 10)}'),
        icon: const Icon(Icons.add), label: const Text('New booking'),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(monthHeatProvider(_month));
          ref.invalidate(dayBoardProvider(_selected));
        },
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
          GestureDetector(
            onHorizontalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v < -200) _go(_month.next());
              if (v > 200) _go(_month.previous());
            },
            child: Column(children: [
              Row(children: [
                IconButton(key: const Key('prev-month'), icon: const Icon(Icons.chevron_left), onPressed: () => _go(_month.previous())),
                Expanded(child: Column(children: [
                  Text(_month.title(locale), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
                ])),
                IconButton(key: const Key('next-month'), icon: const Icon(Icons.chevron_right), onPressed: () => _go(_month.next())),
              ]),
              const SizedBox(height: 4),
              const HeatLegend(),
              const SizedBox(height: 8),
              heat.when(
                loading: () => HeatMonthGrid(month: _month, heat: const {}, selected: _selected, today: _today, onSelect: (d) => setState(() => _selected = d), locale: locale),
                error: (e, _) => FriendlyError(e, onRetry: () => ref.invalidate(monthHeatProvider(_month))),
                data: (h) => HeatMonthGrid(month: _month, heat: h, selected: _selected, today: _today, onSelect: (d) => setState(() => _selected = d), locale: locale),
              ),
            ]),
          ),
          const Divider(height: 24),
          _DayPanel(date: _selected, heat: heat.valueOrNull?[_selected], onBook: _book, onOpen: widget.onOpenBooking, onOpenAppointment: widget.onOpenAppointment, onOpenJob: widget.onOpenJob, locale: locale),
        ]),
      ),
    );
  }
}

class _DayPanel extends ConsumerWidget {
  const _DayPanel({required this.date, required this.heat, required this.onBook, required this.onOpen, required this.locale, this.onOpenAppointment, this.onOpenJob});
  final DateTime date;
  final DayHeat? heat;
  final BookSlot onBook;
  final OpenBooking? onOpen;
  final OpenAppointment? onOpenAppointment, onOpenJob;
  final String locale;

  void _refresh(WidgetRef ref) {
    ref.invalidate(dayBoardProvider(date));
    ref.invalidate(monthHeatProvider);
  }

  Future<void> _run(BuildContext context, WidgetRef ref, Future<void> Function() action, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      messenger.showSuccess(done);
    } catch (e) {
      messenger.showError(e is AppFailure ? e : mapDioError(e));
    } finally {
      _refresh(ref);
    }
  }

  /// Fix 06: pick a truck that is free for the half-days this appointment's time covers.
  Future<void> _assign(BuildContext context, WidgetRef ref, DayBoard board, DayAppointment a) async {
    final free = board.vehicles.where((v) => a.suggestedParts.every((p) => v.slot(p) is FreeSlot)).toList();
    final parts = SlotPart.values.where(a.suggestedParts.contains).map((p) => p.labelEn()).join(' + ');
    final vehicleId = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 16), children: [
          ListTile(title: Text('Assign a truck to ${a.number}'), subtitle: Text('$parts · keeps the agreed time')),
          if (free.isEmpty) const ListTile(leading: Icon(Icons.block), title: Text('No truck is free for that time. Reschedule or free a truck first.')),
          for (final v in free)
            ListTile(key: Key('pick-${v.vehicleId}'), leading: const Icon(Icons.local_shipping_outlined), title: Text(v.name), subtitle: Text(v.registration), onTap: () => Navigator.pop(c, v.vehicleId)),
        ]),
      ),
    );
    if (vehicleId == null || !context.mounted) return;
    await _run(context, ref, () => ref.read(availabilityRepositoryProvider).assignTruck(a.id, vehicleId), 'Truck assigned to ${a.number}');
  }

  /// Fix 14: open the Edit screen; the calendar refreshes when it comes back.
  Future<void> _edit(BuildContext context, WidgetRef ref, DayAppointment a) async {
    await context.push('/appointments/${a.id}/edit');
    _refresh(ref);
  }

  /// Fix 14: tapping a booking (its card, or its slot on the truck board) → what can be done with it.
  Future<void> _actions(BuildContext context, WidgetRef ref, DayBoard b, DayAppointment a) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 16), children: [
          ListTile(title: Text('${a.number} · ${a.customer}', style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(a.status.replaceAll('_', ' '))),
          if (a.canEdit) ListTile(key: const Key('action-edit'), leading: const Icon(Icons.edit_outlined), title: const Text('Edit booking'), subtitle: const Text('Day, truck, price, name, phone, places'), onTap: () => Navigator.pop(c, 'edit')),
          if (a.canConfirm) ListTile(key: const Key('action-confirm'), leading: const Icon(Icons.check), title: const Text('Confirm'), onTap: () => Navigator.pop(c, 'confirm')),
          if (a.canAssignTruck) ListTile(leading: const Icon(Icons.local_shipping_outlined), title: const Text('Assign truck'), onTap: () => Navigator.pop(c, 'truck')),
          if (a.jobNumber != null && onOpenJob != null) ListTile(leading: const Icon(Icons.local_shipping), title: Text('Open ${a.jobNumber}'), onTap: () => Navigator.pop(c, 'job')),
          if (a.canDelete)
            ListTile(key: const Key('action-delete'), leading: Icon(Icons.delete_outline, color: Theme.of(c).colorScheme.error), title: Text('Delete booking', style: TextStyle(color: Theme.of(c).colorScheme.error)), onTap: () => Navigator.pop(c, 'delete')),
          if (!a.canEdit && !a.canDelete) const ListTile(leading: Icon(Icons.lock_outline), title: Text('Started or closed — it can no longer be changed')),
        ]),
      ),
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 'edit':
        await _edit(context, ref, a);
      case 'confirm':
        await _run(context, ref, () => ref.read(availabilityRepositoryProvider).confirmAppointment(a.id), '${a.number} confirmed');
      case 'truck':
        await _assign(context, ref, b, a);
      case 'job':
        onOpenJob!(context, a);
      case 'delete':
        if (await deleteBooking(context, ref, id: a.id, number: a.number)) _refresh(ref);
    }
  }

  Widget _cards(BuildContext context, WidgetRef ref, DayBoard b) {
    final t = Theme.of(context).textTheme;
    final list = b.appointments;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(height: 28),
      Text(list.isEmpty ? 'No appointments on this day' : 'Appointments on this day (${list.length})', key: const Key('day-appointments-title'), style: t.titleMedium),
      for (final a in list)
        AppointmentDayCard(
          appointment: a,
          locale: locale,
          // Fix 14: tapping the card opens Edit / Delete / … (unless the app wired its own details screen)
          onOpen: onOpenAppointment == null ? () => _actions(context, ref, b, a) : () => onOpenAppointment!(context, a),
          onMore: () => _actions(context, ref, b, a),
          onEdit: () => _edit(context, ref, a),
          onOpenJob: onOpenJob == null ? null : () => onOpenJob!(context, a),
          onConfirm: () => _run(context, ref, () => ref.read(availabilityRepositoryProvider).confirmAppointment(a.id), '${a.number} confirmed'),
          onAssignTruck: a.canAssignTruck ? () => _assign(context, ref, b, a) : null,
        ),
    ]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = ref.watch(dayBoardProvider(date));
    final e = EthiopianDate.fromGregorian(date);
    final t = Theme.of(context).textTheme;
    final h = heat;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${e.format(locale: locale)} · ${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}', style: t.titleMedium),
      if (h != null)
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 8),
          child: Text('Morning ${h.freeMorning}/${h.capacityMorning} free · Afternoon ${h.freeAfternoon}/${h.capacityAfternoon} free', style: t.bodySmall),
        ),
      board.when(
        loading: () => const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        error: (err, _) => FriendlyError(err, compact: true, onRetry: () => ref.invalidate(dayBoardProvider(date))),
        data: (b) => b.vehicles.isEmpty
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Padding(padding: EdgeInsets.all(16), child: Text('No active trucks. Add a vehicle to start booking.')),
                _cards(context, ref, b),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  const SizedBox(width: 110),
                  Expanded(child: Center(child: Text('${SlotPart.morning.labelEn()} ${b.morningWindow}', style: t.labelSmall))),
                  Expanded(child: Center(child: Text('${SlotPart.afternoon.labelEn()} ${b.afternoonWindow}', style: t.labelSmall))),
                ]),
                for (final v in b.vehicles)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      SizedBox(width: 110, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(v.name, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                        Text(v.registration, style: t.bodySmall, overflow: TextOverflow.ellipsis),
                      ])),
                      for (final p in SlotPart.values)
                        Expanded(child: _SlotTile(vehicle: v, part: p, date: date, onBook: onBook, onOpen: onOpen ?? (context, s) {
                          // Fix 14: a booked slot opens the same Edit / Delete menu as its card
                          final a = b.appointments.where((x) => x.id == s.appointmentId).firstOrNull;
                          if (a != null) _actions(context, ref, b, a);
                        })),
                    ]),
                  ),
                _cards(context, ref, b), // Fix 06: scroll down → the cards of this date
              ]),
      ),
    ]);
  }
}

class _SlotTile extends StatelessWidget {
  const _SlotTile({required this.vehicle, required this.part, required this.date, required this.onBook, required this.onOpen});
  final VehicleDay vehicle;
  final SlotPart part;
  final DateTime date;
  final BookSlot onBook;
  final OpenBooking? onOpen;

  @override
  Widget build(BuildContext context) {
    final s = vehicle.slot(part);
    final key = Key('slot-${vehicle.vehicleId}-${part.name}');
    final (Color bg, Color fg, String top, String bottom, VoidCallback? tap) = switch (s) {
      FreeSlot() => (HeatColors.free, HeatColors.freeInk, 'Free', 'tap to book', () => onBook(context, vehicle, date, part)),
      BookedSlot(:final number, :final customer, :final jobNumber) => (HeatColors.full, HeatColors.fullInk, jobNumber ?? number, customer, onOpen == null ? null : () => onOpen!(context, s)),
      BlockedSlot(:final reason) => (HeatColors.none, HeatColors.noneInk, 'Unavailable', reason, null),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(10),
          onTap: tap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(top, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13), overflow: TextOverflow.ellipsis),
              Text(bottom, style: TextStyle(color: fg.withValues(alpha: 0.85), fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ),
      ),
    );
  }
}
