import 'dart:async';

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
import '../domain/booking.dart';
import '../../../core/widgets/action_buttons.dart';
import '../../../core/feedback/feedback.dart';

/// Fix 05 (A) — "New booking" as a FULL SCREEN with proportional spacing, replacing the cramped
/// AlertDialog (whose date wrapped onto three lines and which sat on top of a raw DioException).
///
///  Customer  → search existing (name / phone / code) or add new (phone cleaned to +2519…)
///  When      → date in Ethiopian + Gregorian on ONE line, Morning / Afternoon / Full day, days
///  Truck     → the free trucks for that half-day, straight from the booking calendar (Fix 03)
///  Where     → pickup + destination: free text + map pin (Fix 01)
///  Price     → estimated price + notes
///  [ Create booking ] stays at the bottom of the screen.
/// Phones: one column. ≥ 600 dp (tablet / landscape): two columns.
class NewBookingScreen extends ConsumerStatefulWidget {
  const NewBookingScreen({super.key, this.initialDate, this.initialVehicleId, this.initialParts, this.today});
  final DateTime? initialDate;
  final String? initialVehicleId;
  final Set<SlotPart>? initialParts;
  final DateTime? today;

  /// /appointments/new?date=2026-11-22&vehicleId=…&parts=MORNING (links from the booking calendar).
  factory NewBookingScreen.fromQuery(Map<String, String> q) {
    final d = DateTime.tryParse(q['date'] ?? '');
    final parts = (q['parts'] ?? '').split(',').map((p) => switch (p) { 'MORNING' => SlotPart.morning, 'AFTERNOON' => SlotPart.afternoon, _ => null }).whereType<SlotPart>().toSet();
    return NewBookingScreen(initialDate: d == null ? null : DateTime.utc(d.year, d.month, d.day), initialVehicleId: q['vehicleId'], initialParts: parts.isEmpty ? null : parts);
  }

  @override
  ConsumerState<NewBookingScreen> createState() => _NewBookingScreenState();
}

class _NewBookingScreenState extends ConsumerState<NewBookingScreen> {
  final _form = GlobalKey<FormState>();
  // customer
  CustomerLite? _customer;
  bool _newCustomer = false;
  final _search = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  CustomerType _type = CustomerType.residential;
  List<CustomerLite> _results = const [];
  bool _searching = false;
  Timer? _debounce;
  String? _customerError;
  // when + truck
  late DateTime _date;
  late SlotChoice _slot;
  int _days = 1;
  String? _vehicleId;
  String? _truckError;
  // where + price
  PickedLocation? _pickup, _destination;
  final _price = TextEditingController();
  final _notes = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final now = widget.today ?? addisLocal(DateTime.now());
    _date = widget.initialDate ?? DateTime.utc(now.year, now.month, now.day);
    _slot = widget.initialParts == null ? SlotChoice.morning : SlotChoiceX.fromParts(widget.initialParts!);
    _vehicleId = widget.initialVehicleId;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [_search, _name, _phone, _price, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------- customer search
  void _onSearch(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      if (q.trim().length < 2) {
        if (mounted) setState(() => _results = const []);
        return;
      }
      setState(() => _searching = true);
      try {
        final r = await ref.read(bookingRepositoryProvider).searchCustomers(q);
        if (mounted && _search.text == q) setState(() => _results = r.take(6).toList());
      } catch (_) {
        if (mounted) setState(() => _results = const []);
      } finally {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  void _startNewCustomer() {
    final q = _search.text.trim();
    setState(() {
      _newCustomer = true;
      _customerError = null;
      if (normalizeEthiopianPhone(q) != null) {
        _phone.text = q;
      } else if (q.isNotEmpty) {
        _name.text = q;
      }
    });
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime.utc(2020), lastDate: DateTime.utc(2100), helpText: 'Booking date');
    if (d != null) setState(() => _date = DateTime.utc(d.year, d.month, d.day));
  }

  // ---------------------------------------------------------------- submit
  Future<void> _submit({bool acknowledge = false}) async {
    final formOk = _form.currentState!.validate();
    setState(() {
      _customerError = (_customer == null && !_newCustomer) ? 'Choose a customer or add a new one' : null;
      _truckError = _vehicleId == null ? 'Choose a free truck' : null;
    });
    if (!formOk || _customerError != null || _truckError != null) return;
    setState(() => _saving = true);
    final repo = ref.read(bookingRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      var customer = _customer;
      if (customer == null) {
        customer = await repo.createCustomer(name: _name.text, phone: normalizeEthiopianPhone(_phone.text)!, type: _type);
        setState(() {
          _customer = customer;
          _newCustomer = false;
        });
      }
      final draft = BookingDraft(
        customerId: customer.id, date: _date, slot: _slot, days: _days, vehicleId: _vehicleId!,
        pickup: _pickup!, destination: _destination!, price: Money.parse(_price.text.trim()), notes: _notes.text,
      );
      final created = await repo.create(acknowledge ? draft.acknowledged() : draft);
      ref.invalidate(dayBoardProvider);
      ref.invalidate(monthHeatProvider);
      messenger.showSuccess('Booking ${created.number} created');
      if (mounted) Navigator.of(context).maybePop(created);
    } on ConflictFailure catch (f) {
      if (f.code == 'SCHEDULING_WARNINGS' && mounted) {
        final warnings = (f.details is List ? f.details as List : const []).map((w) => (w as Map)['message'].toString()).toList();
        final go = await confirmAction(
          context,
          title: 'Please check',
          kind: ConfirmKind.warning,
          cancelLabel: 'Go back',
          confirmLabel: 'Book anyway',
          confirmKey: const Key('book-anyway'),
          body: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final w in warnings) Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.warning_amber, size: 18), const SizedBox(width: 8), Expanded(child: Text(w))])),
          ])),
        );
        if (go) return _submit(acknowledge: true);
      } else {
        // e.g. SLOT_TAKEN: someone else booked that truck a moment ago → refresh the list.
        ref.invalidate(dayBoardProvider(_date));
        setState(() => _vehicleId = null);
        messenger.showError(f);
      }
    } catch (e) {
      messenger.showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ---------------------------------------------------------------- layout
  @override
  Widget build(BuildContext context) {
    final left = [_section('Customer', _customerSection()), _section('When', _whenSection()), _section('Truck', _truckSection())];
    final right = [_section('Where', _whereSection()), _section('Price & notes', _priceSection())];
    return Scaffold(
      appBar: AppBar(title: const Text('New booking')),
      body: Form(
        key: _form,
        child: LayoutBuilder(builder: (context, box) {
          const pad = EdgeInsets.fromLTRB(16, 8, 16, 24);
          if (box.maxWidth < 600) return ListView(key: const Key('booking-form'), padding: pad, children: [...left, ...right]);
          return SingleChildScrollView(
            key: const Key('booking-form'),
            padding: pad,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left)),
              const SizedBox(width: 24),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right)),
            ]),
          );
        }),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Pressable(enabled: !_saving, child: FilledButton.icon(
            key: const Key('create-booking'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _saving ? null : () => _submit(),
            icon: BusyIcon(busy: _saving, icon: const Icon(Icons.check)),
            label: const Text('Create booking'),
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

  Widget _customerSection() {
    final t = Theme.of(context).textTheme;
    if (_customer != null) {
      return Container(
        decoration: BoxDecoration(border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(8)),
        child: ListTile(
          key: const Key('chosen-customer'),
          leading: const CircleAvatar(child: Icon(Icons.person)),
          title: Text(_customer!.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(_customer!.phone),
          trailing: IconButton(tooltip: 'Change customer', icon: const Icon(Icons.close), onPressed: () => setState(() => _customer = null)),
        ),
      );
    }
    final children = <Widget>[
      Wrap(spacing: 8, runSpacing: 8, children: [
        ChoiceChip(label: const Text('Existing customer'), selected: !_newCustomer, onSelected: (_) => setState(() => _newCustomer = false)),
        ChoiceChip(key: const Key('new-customer'), label: const Text('New customer'), selected: _newCustomer, onSelected: (_) => _startNewCustomer()),
      ]),
      const SizedBox(height: 12),
    ];
    if (!_newCustomer) {
      children.addAll([
        TextField(
          key: const Key('customer-search'),
          controller: _search,
          onChanged: _onSearch,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: 'Search name or phone',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _searching ? const Padding(padding: EdgeInsets.all(14), child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))) : null,
            border: const OutlineInputBorder(),
            errorText: _customerError,
          ),
        ),
        for (final c in _results)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: const Icon(Icons.person_outline),
            title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text([c.phone, if (c.code != null) c.code!].join(' · ')),
            onTap: () => setState(() {
              _customer = c;
              _customerError = null;
              _results = const [];
            }),
          ),
        if (!_searching && _search.text.trim().length >= 2 && _results.isEmpty)
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _startNewCustomer, icon: const Icon(Icons.person_add_alt), label: const Text('Not found — add as new customer'))),
      ]);
    } else {
      final normalized = normalizeEthiopianPhone(_phone.text);
      children.addAll([
        TextFormField(
          key: const Key('customer-name'),
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Full name', border: OutlineInputBorder()),
          validator: (v) => (v ?? '').trim().length < 2 ? 'Write the customer name' : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const Key('customer-phone'),
          controller: _phone,
          keyboardType: TextInputType.phone,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: 'Phone', hintText: '09… or +251…', border: const OutlineInputBorder(), helperText: normalized == null ? null : 'Saved as $normalized'),
          validator: (v) => normalizeEthiopianPhone(v ?? '') == null ? 'Enter an Ethiopian phone number, e.g. 0911 22 33 44' : null,
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final ct in CustomerType.values)
            ChoiceChip(label: Text(ct == CustomerType.residential ? 'Home' : 'Office'), selected: _type == ct, onSelected: (_) => setState(() => _type = ct)),
        ]),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...children, if (_newCustomer && _customerError != null) Text(_customerError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error))]);
  }

  Widget _whenSection() {
    final t = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context).languageCode;
    final et = EthiopianDate.fromGregorian(_date);
    const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final greg = '${wd[_date.weekday - 1]} ${_date.day} ${mo[_date.month - 1]} ${_date.year}';
    final last = _date.add(Duration(days: _days - 1));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        key: const Key('booking-date'),
        onTap: _pickDate,
        borderRadius: BorderRadius.circular(8),
        child: InputDecorator(
          decoration: const InputDecoration(labelText: 'Date', border: OutlineInputBorder(), suffixIcon: Icon(Icons.edit_calendar)),
          // ONE line: Ethiopian · Gregorian. Shrinks instead of wrapping on small screens / large text.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('${et.format(locale: locale)}  ·  $greg', key: const Key('booking-date-text'), maxLines: 1, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final s in SlotChoice.values)
          ChoiceChip(
            key: Key('slot-${s.name}'),
            showCheckmark: false,
            avatar: Icon(switch (s) { SlotChoice.morning => Icons.brightness_5_outlined, SlotChoice.afternoon => Icons.wb_sunny_outlined, SlotChoice.fullDay => Icons.today }, size: 18),
            label: Text(s.label()),
            selected: _slot == s,
            onSelected: (_) => setState(() => _slot = s),
          ),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: Text(_days == 1 ? 'Days: 1' : 'Days: $_days (until ${last.day} ${mo[last.month - 1]})', style: t.bodyMedium)),
        IconButton.outlined(tooltip: 'Fewer days', onPressed: _days > 1 ? () => setState(() => _days--) : null, icon: const Icon(Icons.remove)),
        const SizedBox(width: 8),
        IconButton.outlined(key: const Key('more-days'), tooltip: 'More days', onPressed: _days < 14 ? () => setState(() => _days++) : null, icon: const Icon(Icons.add)),
      ]),
    ]);
  }

  Widget _truckSection() {
    final board = ref.watch(dayBoardProvider(_date));
    final t = Theme.of(context).textTheme;
    final brand = context.brand;
    return board.when(
      loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator()),
      error: (e, _) => FriendlyError(e, compact: true, onRetry: () => ref.invalidate(dayBoardProvider(_date))),
      data: (b) {
        if (b.vehicles.isEmpty) return Text('No trucks are set up yet.', style: t.bodyMedium);
        final free = b.vehicles.where((v) => vehicleFreeFor(v, _slot)).toList();
        // A truck chosen earlier that is not free for the new date / half-day is dropped.
        if (_vehicleId != null && !free.any((v) => v.vehicleId == _vehicleId)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _vehicleId = null);
          });
        }
        final window = switch (_slot) { SlotChoice.morning => b.morningWindow, SlotChoice.afternoon => b.afternoonWindow, SlotChoice.fullDay => '${b.morningWindow.split('–').first}–${b.afternoonWindow.split('–').last}' };
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${free.length} of ${b.vehicles.length} trucks free · ${_slot.label()} $window', key: const Key('free-count'), style: t.bodySmall),
          if (_truckError != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_truckError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error))),
          const SizedBox(height: 4),
          for (final v in b.vehicles) _truckTile(v, vehicleFreeFor(v, _slot), brand),
        ]);
      },
    );
  }

  Widget _truckTile(VehicleDay v, bool free, BrandColors brand) {
    final selected = v.vehicleId == _vehicleId;
    String why() {
      for (final p in _slot.parts) {
        final s = v.slot(p);
        if (s is BookedSlot) return '${p.labelEn()}: ${s.number} · ${s.customer}';
        if (s is BlockedSlot) return '${p.labelEn()}: not available (${s.reason})';
      }
      return '';
    }

    return ListTile(
      key: Key('truck-${v.vehicleId}'),
      enabled: free,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: selected ? Theme.of(context).colorScheme.primary : null),
      title: Text('${v.registration} · ${v.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(free ? 'Free' : why(), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: free ? brand.income : null)),
      onTap: free ? () => setState(() {
            _vehicleId = v.vehicleId;
            _truckError = null;
          }) : null,
    );
  }

  Widget _whereSection() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LocationField(key: const Key('pickup'), label: 'Pickup', initialValue: _pickup, onChanged: (p) => _pickup = p, onSaved: (p) => _pickup = p,
            otherEnd: () => _destination == null ? null : _latLng(_destination!)),
        const SizedBox(height: 12),
        LocationField(key: const Key('destination'), label: 'Destination', initialValue: _destination, onChanged: (p) => _destination = p, onSaved: (p) => _destination = p,
            otherEnd: () => _pickup == null ? null : _latLng(_pickup!)),
      ]);

  Widget _priceSection() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextFormField(
          key: const Key('price'),
          controller: _price,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: const InputDecoration(labelText: 'Estimated price', suffixText: 'ETB', border: OutlineInputBorder()),
          validator: (v) {
            final s = (v ?? '').trim();
            if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(s)) return 'Enter the price, e.g. 15000';
            return Money.parse(s).isNegative || Money.parse(s) == Money.zero ? 'The price must be more than 0' : null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _notes,
          minLines: 2,
          maxLines: 4,
          maxLength: 2000,
          decoration: const InputDecoration(labelText: 'Notes (optional)', hintText: 'Items, floors, packing material…', border: OutlineInputBorder(), alignLabelWithHint: true),
        ),
      ]);
}

LatLng _latLng(PickedLocation p) => LatLng(p.lat, p.lng);
