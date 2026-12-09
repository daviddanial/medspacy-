import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/backend/providers.dart';
import '../../../core/widgets/friendly_error.dart';
import '../../../core/widgets/dual_date_text.dart';
import '../../locations/domain/picked_location.dart';
import '../../locations/presentation/location_field.dart';

class AppointmentView {
  const AppointmentView({
    required this.id, required this.number, required this.status, required this.scheduledStart,
    required this.customerName, required this.customerPhone, required this.pickup, required this.destination,
    required this.price, this.jobNumber,
  });
  final String id;
  final String number;
  final String status;
  final DateTime scheduledStart;
  final String customerName;
  final String customerPhone;
  final String pickup;
  final String destination;
  final String price;
  final String? jobNumber;

  factory AppointmentView.fromJson(Map<String, dynamic> j) {
    final c = (j['customer'] as Map?)?.cast<String, dynamic>() ?? const {};
    final p = (j['pickup'] as Map?)?.cast<String, dynamic>();
    final d = (j['destination'] as Map?)?.cast<String, dynamic>();
    final job = (j['job'] as Map?)?.cast<String, dynamic>();
    return AppointmentView(
      id: j['id'] as String,
      number: j['number'] as String,
      status: j['status'] as String,
      scheduledStart: DateTime.parse(j['scheduledStart'] as String),
      customerName: (c['fullName'] as String?) ?? '',
      customerPhone: (c['primaryPhone'] as String?) ?? '',
      pickup: (p?['addressText'] as String?) ?? '',
      destination: (d?['addressText'] as String?) ?? '',
      price: '${j['estimatedPrice'] ?? ''}',
      jobNumber: job?['number'] as String?,
    );
  }
}

final appointmentsProvider = FutureProvider.autoDispose<List<AppointmentView>>((ref) async {
  final r = await ref.watch(apiClientProvider).dio.get<List<dynamic>>('/appointments');
  return r.data!.cast<Map<String, dynamic>>().map(AppointmentView.fromJson).toList();
});

class AppointmentsScreen extends ConsumerStatefulWidget {
  const AppointmentsScreen({super.key, this.startNew = false, this.initialVehicleId, this.initialDate, this.initialParts = const []});
  final bool startNew;
  final String? initialVehicleId;
  final DateTime? initialDate;
  final List<String> initialParts;

  @override
  ConsumerState<AppointmentsScreen> createState() => _AppointmentsScreenState();
}

class _AppointmentsScreenState extends ConsumerState<AppointmentsScreen> {
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    if (widget.startNew) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_opened) {
          _opened = true;
          _newAppointment();
        }
      });
    }
  }

  void _newAppointment() => showDialog<void>(
        context: context,
        builder: (_) => _NewAppointmentDialog(
          vehicleId: widget.initialVehicleId,
          date: widget.initialDate,
          parts: widget.initialParts,
        ),
      );

  Future<void> _logout() async {
    await ref.read(authRepositoryProvider).logout();
    ref.read(sessionProvider.notifier).state = null;
  }

  @override
  Widget build(BuildContext context) {
    final rows = ref.watch(appointmentsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Appointments'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Account menu',
            onSelected: (v) { if (v == 'logout') _logout(); },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'logout', child: ListTile(leading: Icon(Icons.logout), title: Text('Sign out'))),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newAppointment,
        icon: const Icon(Icons.event_available),
        label: const Text('New appointment'),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(appointmentsProvider.future),
        child: rows.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(children: [Padding(padding: const EdgeInsets.all(24), child: FriendlyError(e, onRetry: () => ref.invalidate(appointmentsProvider)))]),
          data: (list) => list.isEmpty
              ? ListView(children: const [Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No appointments yet.')))])
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => _AppointmentCard(appointment: list[i]),
                ),
        ),
      ),
    );
  }
}

class _AppointmentCard extends ConsumerWidget {
  const _AppointmentCard({required this.appointment});
  final AppointmentView appointment;

  Future<void> _confirm(BuildContext context, WidgetRef ref) async {
    try {
      final r = await ref.read(apiClientProvider).dio.get<List<dynamic>>('/appointments/drivers');
      final drivers = r.data!.cast<Map<String, dynamic>>();
      if (!context.mounted) return;
      if (drivers.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No active driver accounts. Create one under Accounts first.')));
        return;
      }
      final driverId = await showDialog<String>(
        context: context,
        builder: (c) {
          String selected = drivers.first['id'] as String;
          return StatefulBuilder(builder: (c, setState) => AlertDialog(
            title: Text('Confirm ${appointment.number}'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${appointment.customerName} · ${appointment.customerPhone}'),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: selected,
                decoration: const InputDecoration(labelText: 'Driver'),
                items: drivers.map((d) => DropdownMenuItem(value: d['id'] as String, child: Text('${d['fullName']} · ${d['phone'] ?? ''}'))).toList(),
                onChanged: (v) => setState(() => selected = v ?? selected),
              ),
              const SizedBox(height: 8),
              const Text('This creates the job and sends it to the driver.'),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(c, selected), child: const Text('Confirm & assign')),
            ],
          ));
        },
      );
      if (driverId == null) return;
      final dio = ref.read(apiClientProvider).dio;
      final job = await dio.post<Map<String, dynamic>>('/jobs/from-appointment/${appointment.id}', data: const {});
      final jobId = job.data!['id'] as String;
      await dio.post<void>('/jobs/$jobId/assignments', data: {
        'crew': [{'employeeId': driverId, 'role': 'DRIVER'}],
      });
      final driverName = drivers.firstWhere((d) => d['id'] == driverId)['fullName'];
      ref.invalidate(appointmentsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Confirmed — ${job.data!['number']} sent to $driverName')));
      }
    } on AppFailure catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } on DioException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mapDioError(e).message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = appointment.status != 'CONVERTED_TO_JOB' && appointment.status != 'CANCELLED';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${appointment.number} · ${appointment.customerName}', style: Theme.of(context).textTheme.titleMedium)),
            Chip(label: Text(appointment.status)),
          ]),
          const SizedBox(height: 4),
          DualDateText(appointment.scheduledStart),
          const Divider(),
          Text('Pickup: ${appointment.pickup}'),
          Text('Destination: ${appointment.destination}'),
          const SizedBox(height: 4),
          Text('Price: ${appointment.price} ETB'),
          const SizedBox(height: 10),
          Row(children: [
            if (appointment.jobNumber != null) Chip(avatar: const Icon(Icons.local_shipping, size: 18), label: Text(appointment.jobNumber!)),
            const Spacer(),
            if (pending)
              FilledButton.icon(onPressed: () => _confirm(context, ref), icon: const Icon(Icons.check), label: const Text('Confirm'))
            else if (appointment.jobNumber == null)
              const Text('Closed'),
          ]),
        ]),
      ),
    );
  }
}

class _NewAppointmentDialog extends ConsumerStatefulWidget {
  const _NewAppointmentDialog({this.vehicleId, this.date, this.parts = const []});
  final String? vehicleId;
  final DateTime? date;
  final List<String> parts;

  @override
  ConsumerState<_NewAppointmentDialog> createState() => _NewAppointmentDialogState();
}

class _NewAppointmentDialogState extends ConsumerState<_NewAppointmentDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _price = TextEditingController(text: '15000.00');
  PickedLocation? _pickupPin;
  PickedLocation? _destinationPin;
  late DateTime _date = widget.date ?? DateTime.now().add(const Duration(days: 1));
  TimeOfDay _time = const TimeOfDay(hour: 9, minute: 0);
  bool _busy = false;
  String? _error;

  bool get _slotBooking => widget.vehicleId != null && widget.parts.isNotEmpty;

  @override
  void dispose() {
    _name.dispose(); _phone.dispose(); _price.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
    if (d != null) setState(() => _date = d);
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time);
    if (t != null) setState(() => _time = t);
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      final dio = ref.read(apiClientProvider).dio;
      final customer = await dio.post<Map<String, dynamic>>('/customers', data: {
        'fullName': _name.text.trim(),
        'primaryPhone': _phone.text.trim(),
        'customerType': 'RESIDENTIAL',
        'leadSource': 'WALK_IN',
      });
      final start = DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);
      final slotDate = '${_date.year.toString().padLeft(4, '0')}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';
      await dio.post<Map<String, dynamic>>('/appointments', data: {
        'customerId': customer.data!['id'],
        if (_slotBooking)
          'slot': {'vehicleId': widget.vehicleId, 'date': slotDate, 'parts': widget.parts, 'days': 1}
        else
          'when': {'scheduledStart': start.toUtc().toIso8601String()},
        'pickup': _pickupPin!.toApi(),
        'destination': _destinationPin!.toApi(),
        'estimatedPrice': _price.text.trim(),
        'acknowledgeWarnings': true,
      });
      ref.invalidate(appointmentsProvider);
      if (mounted) Navigator.of(context).pop();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Appointment created — now confirm and assign a driver.')));
    } on AppFailure catch (e) {
      setState(() => _error = e.message);
    } on DioException catch (e) {
      setState(() => _error = mapDioError(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New appointment'),
      content: SizedBox(width: 460, child: SingleChildScrollView(
        child: Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextFormField(controller: _name, decoration: const InputDecoration(labelText: 'Customer name'), validator: (v) => (v ?? '').trim().length < 2 ? 'Required' : null),
          TextFormField(controller: _phone, decoration: const InputDecoration(labelText: 'Phone (09...)'), keyboardType: TextInputType.phone, validator: (v) => (v ?? '').trim().length < 7 ? 'Required' : null),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: _busy ? null : _pickDate, icon: const Icon(Icons.calendar_month), label: Text('${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}'))),
            if (!_slotBooking) ...[
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(onPressed: _busy ? null : _pickTime, icon: const Icon(Icons.schedule), label: Text(_time.format(context)))),
            ],
          ]),
          if (_slotBooking) Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('Truck slot: ${widget.parts.join(' + ')}', style: Theme.of(context).textTheme.bodySmall),
          ),
          LocationField(label: 'Pickup — address and map pin', onChanged: (v) => _pickupPin = v, otherEnd: () => _destinationPin == null ? null : LatLng(_destinationPin!.lat, _destinationPin!.lng)),
          LocationField(label: 'Destination — address and map pin', onChanged: (v) => _destinationPin = v, otherEnd: () => _pickupPin == null ? null : LatLng(_pickupPin!.lat, _pickupPin!.lng)),
          TextFormField(controller: _price, decoration: const InputDecoration(labelText: 'Estimated price (ETB)'), keyboardType: const TextInputType.numberWithOptions(decimal: true), validator: (v) => RegExp(r'^\d+(\.\d{1,2})?$').hasMatch((v ?? '').trim()) ? null : 'Invalid price'),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ])),
      )),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _submit, child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Create')),
      ],
    );
  }
}
