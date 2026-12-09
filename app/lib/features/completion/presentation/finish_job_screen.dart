import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/backend/providers.dart';
import '../../../core/geo/geo.dart';
import '../../moving_jobs/domain/moving_job.dart';
import '../../../core/widgets/action_buttons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/feedback/feedback.dart';

/// DRIVER — "Finish job".
/// 1. takes a fresh GPS fix (up to 20 s, shows accuracy);
/// 2. opens the map centred on it, with the destination flag and its radius;
/// 3. driver confirms the pin (or moves the map if GPS is wrong — this is flagged to the dispatcher);
/// 4. recipient name + note (note required when far from the destination);
/// 5. submit -> outbox (works offline) -> dispatcher confirms.
class FinishJobScreen extends ConsumerStatefulWidget {
  const FinishJobScreen({super.key, required this.job, this.destinationRadiusM = 300});
  final MovingJob job;
  final int destinationRadiusM;

  @override
  ConsumerState<FinishJobScreen> createState() => _FinishJobScreenState();
}

class _FinishJobScreenState extends ConsumerState<FinishJobScreen> {
  final _map = MapController();
  final _recipient = TextEditingController();
  final _note = TextEditingController();
  Position? _fix;
  LatLng? _pin;
  bool _moved = false;
  bool _locating = true;
  bool _sending = false;
  String? _error;

  LatLng? get _dest => widget.job.destination.lat != null && widget.job.destination.lng != null ? LatLng(widget.job.destination.lat!, widget.job.destination.lng!) : null;

  @override
  void initState() {
    super.initState();
    _locate();
  }

  @override
  void dispose() {
    _recipient.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    setState(() => _locating = true);
    try {
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 20)));
      final here = LatLng(p.latitude, p.longitude);
      setState(() {
        _fix = p;
        _pin = here;
        _moved = false;
      });
      _map.move(here, 17);
    } catch (_) {
      // No fix (GPS off / indoors): start from the destination and let the driver place the pin; flagged NO_GPS_FIX.
      setState(() {
        _pin ??= _dest ?? const LatLng(9.0107, 38.7613);
        _error = 'No GPS signal. Turn on location or move the map so the pin is where you are.';
      });
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  double? get _distance => _pin == null || _dest == null ? null : distanceMeters(_pin!.latitude, _pin!.longitude, _dest!.latitude, _dest!.longitude);
  bool get _far => (_distance ?? 0) > widget.destinationRadiusM;

  /// True when sent (the screen then closes). Fix 17: called by the slide.
  Future<bool> _submit() async {
    if (_pin == null) return false;
    if (_far && _note.text.trim().length < 5) {
      setState(() => _error = 'You are ${formatDistance(_distance!)} from the destination. Explain why in the note.');
      return false;
    }
    setState(() => _sending = true);
    final f = _fix;
    await ref.read(completionRepositoryProvider).submit(
          widget.job.id,
          pinLat: _pin!.latitude, pinLng: _pin!.longitude, pinMoved: _moved,
          gpsFix: f == null ? null : (lat: f.latitude, lng: f.longitude, accuracyM: f.accuracy, at: f.timestamp, isMock: f.isMocked),
          recipientName: _recipient.text.trim(), note: _note.text.trim(),
        );
    if (!mounted) return true;
    context.feedback.showSuccess('Sent. The dispatcher will confirm the completion.');
    Navigator.of(context).pop(true);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final dest = _dest;
    return Scaffold(
      appBar: AppBar(title: Text('Finish ${widget.job.number}')),
      body: Column(children: [
        Expanded(
          child: _pin == null
              ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Getting your location…')]))
              : Stack(children: [
                  FlutterMap(
                    mapController: _map,
                    options: MapOptions(
                      initialCenter: _pin!, initialZoom: 17,
                      onPositionChanged: (camera, hasGesture) {
                        if (hasGesture) {
                          setState(() {
                            _pin = camera.center;
                            _moved = true;
                          });
                        }
                      },
                    ),
                    children: [
                      TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.example.logistics'),
                      if (dest != null)
                        CircleLayer(circles: [CircleMarker(point: dest, radius: widget.destinationRadiusM.toDouble(), useRadiusInMeter: true, color: Colors.green.withValues(alpha: 0.15), borderColor: Colors.green, borderStrokeWidth: 2)]),
                      MarkerLayer(markers: [
                        if (dest != null) Marker(point: dest, child: const Icon(Icons.flag, color: Colors.green, size: 32)),
                        if (_fix != null) Marker(point: LatLng(_fix!.latitude, _fix!.longitude), child: const Icon(Icons.my_location, color: Colors.blue, size: 20)),
                      ]),
                    ],
                  ),
                  const IgnorePointer(child: Center(child: Padding(padding: EdgeInsets.only(bottom: 40), child: Icon(Icons.location_on, size: 48, color: Colors.red)))),
                  Positioned(right: 12, bottom: 12, child: FloatingActionButton.small(heroTag: 'relocate', onPressed: _locating ? null : _locate, child: const Icon(Icons.gps_fixed))),
                ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_fix != null) Text('GPS accuracy ±${_fix!.accuracy.round()} m${_moved ? ' · pin moved by hand' : ''}', style: Theme.of(context).textTheme.bodySmall),
              if (_distance != null)
                Row(children: [
                  // Fix 12: icons, not ⚠ / ✓ characters (the web app would need an extra font from Google)
                  Icon(_far ? Icons.warning_amber_rounded : Icons.check_circle_outline, size: 18, color: _far ? Colors.orange.shade900 : Colors.green.shade800),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(_far ? '${formatDistance(_distance!)} from the destination' : 'At the destination (${formatDistance(_distance!)})',
                        style: TextStyle(fontWeight: FontWeight.w600, color: _far ? Colors.orange.shade900 : Colors.green.shade800)),
                  ),
                ]),
              const SizedBox(height: 8),
              TextField(controller: _recipient, decoration: const InputDecoration(labelText: 'Received by (name)', border: OutlineInputBorder(), isDense: true)),
              const SizedBox(height: 8),
              TextField(controller: _note, decoration: InputDecoration(labelText: _far ? 'Note (required — why not at the destination?)' : 'Note (optional)', border: const OutlineInputBorder(), isDense: true), maxLines: 2),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
              const SizedBox(height: 8),
              // Fix 17: slide to send — the last step of a job cannot be sent by a stray tap
              SlideToConfirm(
                key: const Key('submit-completion'),
                label: 'Send completion',
                icon: Icons.task_alt,
                color: context.brand.income,
                onColor: context.brand.onIncome,
                enabled: _pin != null && !_sending,
                onConfirm: _submit,
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
