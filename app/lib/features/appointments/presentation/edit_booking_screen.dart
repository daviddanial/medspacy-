import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/backend/providers.dart';
import '../../../core/calendar/ethiopian_date.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/friendly_error.dart';
import '../../booking_calendar/domain/availability.dart';
import '../../booking_calendar/presentation/fleet_calendar_screen.dart' show dayBoardProvider, monthHeatProvider;
import '../../locations/domain/picked_location.dart';
import '../../locations/presentation/location_field.dart';
import '../domain/appointment_edit.dart';
import '../domain/booking.dart';
import '../../../core/widgets/action_buttons.dart';
import '../../../core/feedback/feedback.dart';

/// Fix 14 — the booking as it is now (for the Edit screen).
final appointmentDetailsProvider = FutureProvider.autoDispose.family<AppointmentDetails, String>((ref, id) => ref.watch(appointmentEditRepositoryProvider).details(id));

/// Fix 14 — "Edit booking": another day (Ethiopian + Gregorian), Morning / Afternoon / Full day,
/// another truck, price, customer name and phone, pickup, destination, notes. Delete is in the app bar.
/// Moving it to another day takes it away from its driver: drivers accept a booking on its day.
class EditBookingScreen extends ConsumerWidget {
  const EditBookingScreen({super.key, required this.appointmentId, this.today});
  final String appointmentId;
  final DateTime? today; // injectable for tests (UTC midnight of the Addis date)

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(appointmentDetailsProvider(appointmentId));
    return d.when(
      loading: () => Scaffold(appBar: AppBar(title: const Text('Edit booking')), body: const Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(appBar: AppBar(title: const Text('Edit booking')), body: FriendlyError(e, onRetry: () => ref.invalidate(appointmentDetailsProvider(appointmentId)))),
      data: (a) => _EditForm(key: ValueKey(a.id), details: a, today: today),
    );
  }
}

class _EditForm extends ConsumerStatefulWidget {
  const _EditForm({super.key, required this.details, this.today});
  final AppointmentDetails details;
  final DateTime? today;
  @override
  ConsumerState<_EditForm> createState() => _EditFormState();
}

class _EditFormState extends ConsumerState<_EditForm> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name, _phone, _price, _notes;
  late DateTime _date;
  late SlotChoice _slot;
  late int _days;
  String? _vehicleId;
  String? _truckError;
  late PickedLocation _pickup, _destination;
  late bool _confirmed;
  bool _saving = false;

  AppointmentDetails get a => widget.details;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: a.customerName);
    _phone = TextEditingController(text: a.customerPhone);
    _price = TextEditingController(text: a.price.toApi().replaceFirst(RegExp(r'\.00$'), ''));
    _notes = TextEditingController(text: a.notes ?? '');
    _date = a.date;
    _slot = a.slot;
    _days = a.days;
    _vehicleId = a.vehicleId;
    _pickup = a.pickup;
    _destination = a.destination;
    _confirmed = a.confirmed;
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _price, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _moved => _vehicleId != null && (_date != a.date || _slot != a.slot || _days != a.days || _vehicleId != a.vehicleId);
  bool get _otherDay => _date != a.date;

  /// A half-day is free for this booking if nobody holds it, or this booking itself holds it.
  bool _freeFor(VehicleDay v) => _slot.parts.every((p) {
        final s = v.slot(p);
        return s is FreeSlot || (s is BookedSlot && s.appointmentId == a.id);
      });

  Future<void> _pickDate() async {
    final now = widget.today ?? addisLocal(DateTime.now());
    final today = DateTime.utc(now.year, now.month, now.day);
    final d = await showDatePicker(context: context, initialDate: _date.isBefore(today) ? today : _date, firstDate: today, lastDate: DateTime.utc(2100), helpText: 'New date');
    if (d != null) setState(() => _date = DateTime.utc(d.year, d.month, d.day));
  }

  Future<void> _save() async {
    final ok = _form.currentState!.validate();
    setState(() => _truckError = _vehicleId == null ? 'Choose a free truck' : null);
    if (!ok || _truckError != null) return;
    final patch = AppointmentPatch.diff(a,
        date: _date, slot: _slot, days: _days, vehicleId: _vehicleId, price: Money.parse(_price.text.trim()),
        customerName: _name.text, customerPhone: _phone.text, pickup: _pickup, destination: _destination, notes: _notes.text, confirmed: _confirmed);
    final messenger = ScaffoldMessenger.of(context);
    if (patch.isEmpty) {
      messenger.showInfo('Nothing was changed');
      return;
    }
    setState(() => _saving = true);
    try {
      final r = await ref.read(appointmentEditRepositoryProvider).update(a.id, patch);
      ref.invalidate(dayBoardProvider);
      ref.invalidate(monthHeatProvider);
      ref.invalidate(appointmentDetailsProvider(a.id));
      final e = EthiopianDate.fromGregorian(_date);
      messenger.showSuccess([
        '${r.number} saved',
        if (patch.moves) 'now on ${e.format()}',
        if (r.driverReleased) 'the driver no longer has it — drivers get it on its day',
      ].join(' — '));
      if (mounted) Navigator.of(context).maybePop(true);
    } on AppFailure catch (f) {
      if (f is ConflictFailure && f.code == 'SLOT_TAKEN') {
        ref.invalidate(dayBoardProvider(_date));
        setState(() => _vehicleId = null);
      }
      messenger.showError(f);
    } catch (e) {
      messenger.showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final locked = !a.canEdit;
    return Scaffold(
      appBar: AppBar(title: Text('Edit ${a.number}'), actions: [
        if (a.canDelete)
          IconButton(
            key: const Key('delete-booking'),
            tooltip: 'Delete booking',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              if (await deleteBooking(context, ref, id: a.id, number: a.number) && context.mounted) Navigator.of(context).maybePop(true);
            },
          ),
      ]),
      body: locked
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Row(key: const Key('edit-locked'), crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.lock_outline),
                const SizedBox(width: 12),
                Expanded(child: Text(a.lockedReason ?? 'This booking can no longer be changed', style: t.bodyLarge)),
              ]),
            )
          : Form(
              key: _form,
              child: ListView(key: const Key('edit-form'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                if (a.jobNumber != null || a.driver != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text([if (a.jobNumber != null) a.jobNumber!, if (a.driver != null) 'Driver: ${a.driver}'].join(' · '), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                _section('Customer', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  TextFormField(
                    key: const Key('edit-name'),
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Customer name', border: OutlineInputBorder(), helperText: 'Changes the name on all of this customer\'s bookings'),
                    validator: (v) => (v ?? '').trim().length < 2 ? 'Write the customer name' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('edit-phone'),
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Phone', hintText: '09… or +251…', border: OutlineInputBorder()),
                    validator: (v) => normalizeEthiopianPhone(v ?? '') == null ? 'Enter an Ethiopian phone number, e.g. 0911 22 33 44' : null,
                  ),
                ])),
                _section('When', _whenSection()),
                _section('Truck', _truckSection()),
                _section('Where', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  LocationField(key: const Key('edit-pickup'), label: 'Pickup', initialValue: _pickup, onChanged: (p) => _pickup = p, onSaved: (p) => _pickup = p ?? _pickup,
                      otherEnd: () => LatLng(_destination.lat, _destination.lng)),
                  const SizedBox(height: 12),
                  LocationField(key: const Key('edit-destination'), label: 'Destination', initialValue: _destination, onChanged: (p) => _destination = p, onSaved: (p) => _destination = p ?? _destination,
                      otherEnd: () => LatLng(_pickup.lat, _pickup.lng)),
                ])),
                _section('Price & notes', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  TextFormField(
                    key: const Key('edit-price'),
                    controller: _price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                    decoration: const InputDecoration(labelText: 'Price', suffixText: 'ETB', border: OutlineInputBorder()),
                    validator: (v) {
                      final s = (v ?? '').trim();
                      if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(s)) return 'Enter the price, e.g. 15000';
                      return Money.parse(s) == Money.zero ? 'The price must be more than 0' : null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('edit-notes'),
                    controller: _notes,
                    minLines: 2,
                    maxLines: 4,
                    maxLength: 2000,
                    decoration: const InputDecoration(labelText: 'Notes (optional)', border: OutlineInputBorder(), alignLabelWithHint: true),
                  ),
                ])),
              ]),
            ),
      bottomNavigationBar: locked
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Pressable(enabled: !_saving, child: FilledButton.icon(
                  key: const Key('save-booking'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: _saving ? null : _save,
                  icon: BusyIcon(busy: _saving, icon: const Icon(Icons.check)),
                  label: const Text('Save changes'),
                )),
              ),
            ),
    );
  }

  Widget _section(String title, Widget child) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
          const SizedBox(height: 8),
          child,
        ]),
      );

  Widget _whenSection() {
    final t = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context).languageCode;
    final et = EthiopianDate.fromGregorian(_date);
    const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final greg = '${wd[_date.weekday - 1]} ${_date.day} ${mo[_date.month - 1]} ${_date.year}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        key: const Key('edit-date'),
        onTap: _pickDate,
        borderRadius: BorderRadius.circular(8),
        child: InputDecorator(
          decoration: const InputDecoration(labelText: 'Date', border: OutlineInputBorder(), suffixIcon: Icon(Icons.edit_calendar)),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('${et.format(locale: locale)}  ·  $greg', key: const Key('edit-date-text'), maxLines: 1, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final s in SlotChoice.values)
          ChoiceChip(key: Key('edit-slot-${s.name}'), showCheckmark: false, label: Text(s.label()), selected: _slot == s, onSelected: (_) => setState(() => _slot = s)),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: Text('Days: $_days', style: t.bodyMedium)),
        IconButton.outlined(tooltip: 'Fewer days', onPressed: _days > 1 ? () => setState(() => _days--) : null, icon: const Icon(Icons.remove)),
        const SizedBox(width: 8),
        IconButton.outlined(tooltip: 'More days', onPressed: _days < 14 ? () => setState(() => _days++) : null, icon: const Icon(Icons.add)),
      ]),
      if (_moved) ...[
        SwitchListTile(
          key: const Key('edit-confirmed'),
          contentPadding: EdgeInsets.zero,
          title: const Text('The customer agreed to the new date'),
          subtitle: Text(_confirmed ? 'Stays confirmed' : 'Waits for Confirm'),
          value: _confirmed,
          onChanged: (v) => setState(() => _confirmed = v),
        ),
        if (_otherDay && a.driver != null)
          Container(
            key: const Key('edit-driver-warning'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: context.brand.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(8)),
            child: Text('${a.driver} will no longer have it. Drivers get it again on the new day.', style: t.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
          ),
      ],
    ]);
  }

  Widget _truckSection() {
    final board = ref.watch(dayBoardProvider(_date));
    final t = Theme.of(context).textTheme;
    return board.when(
      loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator()),
      error: (e, _) => FriendlyError(e, compact: true, onRetry: () => ref.invalidate(dayBoardProvider(_date))),
      data: (b) {
        if (b.vehicles.isEmpty) return Text('No trucks are set up yet.', style: t.bodyMedium);
        final free = b.vehicles.where(_freeFor).toList();
        if (_vehicleId != null && !free.any((v) => v.vehicleId == _vehicleId)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _vehicleId = null);
          });
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${free.length} of ${b.vehicles.length} trucks free · ${_slot.label()}', key: const Key('edit-free-count'), style: t.bodySmall),
          if (_truckError != null) Text(_truckError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
          for (final v in b.vehicles)
            Builder(builder: (context) {
              final ok = _freeFor(v);
              final selected = v.vehicleId == _vehicleId;
              return ListTile(
                key: Key('edit-truck-${v.vehicleId}'),
                enabled: ok,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: selected ? Theme.of(context).colorScheme.primary : null),
                title: Text('${v.registration} · ${v.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(ok ? 'Free' : 'Booked or not available'),
                onTap: ok ? () => setState(() { _vehicleId = v.vehicleId; _truckError = null; }) : null,
              );
            }),
        ]);
      },
    );
  }
}

/// Fix 14 — "Delete APT-…?" with a reason. Returns true when it was deleted.
Future<bool> deleteBooking(BuildContext context, WidgetRef ref, {required String id, required String number}) async {
  final reason = TextEditingController();
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => ConfirmDialog(
        title: 'Delete $number?',
        kind: ConfirmKind.danger,
        cancelLabel: 'Keep it',
        confirmLabel: 'Delete',
        confirmKey: const Key('delete-ok'),
        canConfirm: reason.text.trim().length >= 3,
        body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('The move will not take place. It disappears from the calendar and from the drivers, and the truck becomes free. This cannot be undone.'),
          const SizedBox(height: 12),
          TextField(
            key: const Key('delete-reason'),
            controller: reason,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Reason', hintText: 'e.g. the customer cancelled', border: OutlineInputBorder()),
          ),
        ]),
      ),
    ),
  );
  if (go != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await withProgress(context, 'Deleting $number…', () => ref.read(appointmentEditRepositoryProvider).delete(id, reason.text));
    ref.invalidate(dayBoardProvider);
    ref.invalidate(monthHeatProvider);
    messenger.showSuccess('$number deleted');
    return true;
  } catch (e) {
    messenger.showError(e is AppFailure ? e : mapDioError(e));
    return false;
  }
}
