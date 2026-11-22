import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/backend/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../domain/fleet.dart';

/// Admin live fleet map (OpenStreetMap tiles via flutter_map — no API key in the app).
/// Honesty rules: markers are re-evaluated every 10 s; anything older than the live threshold is
/// drawn grey with "last seen X min ago" — an old position is never presented as live.
class LiveMapScreen extends ConsumerStatefulWidget {
  const LiveMapScreen({super.key});
  @override
  ConsumerState<LiveMapScreen> createState() => _LiveMapScreenState();
}

class _LiveMapScreenState extends ConsumerState<LiveMapScreen> {
  final Map<String, FleetVehicle> _fleet = {};
  StreamSubscription<PositionUpdate>? _sub;
  Timer? _ticker;
  FleetVehicle? _selected;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    _ticker = Timer.periodic(const Duration(seconds: 10), (_) => setState(() {}));
  }

  Future<void> _load() async {
    final repo = ref.read(gpsRepositoryProvider);
    try {
      final list = await repo.liveFleet();
      setState(() => _fleet..clear()..addEntries(list.map((v) => MapEntry(v.vehicleId, v))));
      _sub ??= repo.positions().listen((p) {
        final v = _fleet[p.vehicleId];
        if (v == null) return;
        // Ignore out-of-order (older) fixes.
        if (v.lastFixAt != null && p.at.isBefore(v.lastFixAt!)) return;
        setState(() => _fleet[p.vehicleId] = v.withPosition(p.lat, p.lng, p.at, p.source));
      });
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ticker?.cancel();
    super.dispose();
  }

  Color _color(SignalState s) => switch (s) {
        SignalState.live => AppColors.signalLive,
        SignalState.stale => AppColors.signalStale,
        SignalState.noFix => Colors.orange,
        SignalState.offline => AppColors.signalOffline,
      };

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toUtc();
    final withPos = _fleet.values.where((v) => v.lat != null).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Live fleet'), actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))]),
      body: _error != null
          ? Center(child: Text(_error!))
          : Stack(children: [
              FlutterMap(
                options: const MapOptions(initialCenter: LatLng(8.9806, 38.7578), initialZoom: 12), // Addis Ababa
                children: [
                  TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.example.moving_ops'),
                  if (_selected?.pickup != null || _selected?.destination != null)
                    MarkerLayer(markers: [
                      if (_selected!.pickup != null) Marker(point: LatLng(_selected!.pickup!.lat, _selected!.pickup!.lng), child: const Icon(Icons.trip_origin, color: Colors.blue)),
                      if (_selected!.destination != null) Marker(point: LatLng(_selected!.destination!.lat, _selected!.destination!.lng), child: const Icon(Icons.flag, color: Colors.red)),
                    ]),
                  MarkerLayer(markers: [
                    for (final v in withPos)
                      Marker(
                        point: LatLng(v.lat!, v.lng!),
                        width: 44,
                        height: 44,
                        child: GestureDetector(
                          onTap: () => setState(() => _selected = v),
                          child: Icon(Icons.local_shipping, size: 34, color: _color(v.signalAt(now))),
                        ),
                      ),
                  ]),
                ],
              ),
              if (_selected != null) Positioned(left: 12, right: 12, bottom: 12, child: _VehicleSheet(v: _fleet[_selected!.vehicleId]!, now: now, color: _color)),
            ]),
    );
  }
}

class _VehicleSheet extends StatelessWidget {
  const _VehicleSheet({required this.v, required this.now, required this.color});
  final FleetVehicle v;
  final DateTime now;
  final Color Function(SignalState) color;

  @override
  Widget build(BuildContext context) {
    final s = v.signalAt(now);
    final age = v.lastFixAt == null ? null : now.difference(v.lastFixAt!).inMinutes;
    final status = switch (s) {
      SignalState.live => 'LIVE',
      SignalState.stale => 'Last seen $age min ago',
      SignalState.noFix => 'Weak GPS signal',
      SignalState.offline => age == null ? 'No location yet' : 'OFFLINE · last known $age min ago',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: Text('${v.registration} · ${v.name}', style: Theme.of(context).textTheme.titleMedium)),
            Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: color(s), borderRadius: BorderRadius.circular(12)), child: Text(status, style: const TextStyle(color: Colors.white, fontSize: 12))),
          ]),
          const SizedBox(height: 6),
          Text('Driver: ${v.driverName ?? '—'}'),
          Text('Job: ${v.jobNumber ?? '—'} ${v.customer != null ? '· ${v.customer}' : ''}'),
          Text('Source: ${v.source == GpsSource.device ? 'Vehicle tracker' : v.source == GpsSource.phone ? 'Driver phone' : '—'}'),
        ]),
      ),
    );
  }
}
