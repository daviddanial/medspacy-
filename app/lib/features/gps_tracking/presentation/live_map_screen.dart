import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/backend/providers.dart';
import '../../../core/geo/map_tiles.dart';
import '../../../core/theme/app_theme.dart';
import '../domain/fleet.dart';
import '../../../core/widgets/friendly_error.dart';
import '../../../core/calendar/ethiopian_date.dart';
import 'share_live_sheet.dart';
import 'truck_marker.dart';

/// Admin live fleet map (OpenStreetMap tiles via flutter_map — no API key in the app).
/// Fix 08 — tap a truck: the map FOLLOWS it as it moves (like Telegram live location), draws today's
/// trail, and "Share live" sends a link anyone can open to follow it. Dragging the map stops following.
/// Honesty rules: markers are re-evaluated every 10 s; anything older than the live threshold is
/// drawn grey with "last seen X min ago" — an old position is never presented as live.
class LiveMapScreen extends ConsumerStatefulWidget {
  const LiveMapScreen({super.key});
  @override
  ConsumerState<LiveMapScreen> createState() => _LiveMapScreenState();
}

class _LiveMapScreenState extends ConsumerState<LiveMapScreen> with SingleTickerProviderStateMixin {
  final Map<String, FleetVehicle> _fleet = {};
  StreamSubscription<PositionUpdate>? _sub;
  Timer? _ticker;
  FleetVehicle? _selected;
  String? _error;
  final _map = MapController();
  Timer? _poll;

  Future<void> _refreshPositions() async {
    try {
      final list = await ref.read(gpsRepositoryProvider).liveFleet();
      if (!mounted) return;
      final now = DateTime.now();
      setState(() {
        for (final v in list) {
          final old = _fleet[v.vehicleId];
          _fleet[v.vehicleId] = v;
          if (v.lat == null) continue;
          final changed = old?.lat != v.lat || old?.lng != v.lng;
          if (changed) {
            (_motion[v.vehicleId] ??= TruckMotion(LatLng(v.lat!, v.lng!))).moveTo(LatLng(v.lat!, v.lng!), now);
            (_trail[v.vehicleId] ??= []).add(LatLng(v.lat!, v.lng!));
            if (_follow && _selected?.vehicleId == v.vehicleId) _map.move(LatLng(v.lat!, v.lng!), _map.camera.zoom);
          }
        }
      });
    } catch (_) {/* next tick */}
  }
  // Fix 08 (D.4): the truck glides to each new fix, turns to its direction, and pulses while live
  final Map<String, TruckMotion> _motion = {};
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();
  bool _follow = false;
  final Map<String, List<LatLng>> _trail = {};

  Future<void> _select(FleetVehicle v) async {
    setState(() {
      _selected = v;
      _follow = true;
    });
    if (v.lat != null) _map.move(LatLng(v.lat!, v.lng!), _map.camera.zoom < 15 ? 15 : _map.camera.zoom);
    try {
      final today = addisLocal(DateTime.now());
      final h = await ref.read(gpsRepositoryProvider).history(v.vehicleId, DateTime.utc(today.year, today.month, today.day));
      if (mounted) setState(() => _trail[v.vehicleId] = [for (final p in h) LatLng(p.lat, p.lng)]);
    } catch (_) {/* the trail is a nice-to-have */}
  }

  @override
  void initState() {
    super.initState();
    _load();
    _ticker = Timer.periodic(const Duration(seconds: 10), (_) => setState(() {}));
    // Fix 10: also ask the server every 8 s (like the shared link page). The live socket can be cut by
    // a proxy or a weak network; this keeps the trucks moving on the office map anyway.
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _refreshPositions());
  }

  Future<void> _load() async {
    final repo = ref.read(gpsRepositoryProvider);
    try {
      final list = await repo.liveFleet();
      setState(() {
        _fleet..clear()..addEntries(list.map((v) => MapEntry(v.vehicleId, v)));
        for (final v in list) {
          if (v.lat != null) _motion.putIfAbsent(v.vehicleId, () => TruckMotion(LatLng(v.lat!, v.lng!)));
        }
      });
      _sub ??= repo.positions().listen((p) {
        final v = _fleet[p.vehicleId];
        if (v == null) return;
        // Ignore out-of-order (older) fixes.
        if (v.lastFixAt != null && p.at.isBefore(v.lastFixAt!)) return;
        setState(() {
          _fleet[p.vehicleId] = v.withPosition(p.lat, p.lng, p.at, p.source);
          (_motion[p.vehicleId] ??= TruckMotion(LatLng(p.lat, p.lng))).moveTo(LatLng(p.lat, p.lng), DateTime.now());
          (_trail[p.vehicleId] ??= []).add(LatLng(p.lat, p.lng));
        });
        if (_follow && _selected?.vehicleId == p.vehicleId) _map.move(LatLng(p.lat, p.lng), _map.camera.zoom);
      });
    } catch (e) {
      setState(() => _error = FriendlyError.messageOf(e));
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ticker?.cancel();
    _pulse.dispose();
    _poll?.cancel();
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
                mapController: _map,
                options: MapOptions(
                  initialCenter: const LatLng(8.9806, 38.7578), initialZoom: 12, // Addis Ababa
                  onPositionChanged: (_, hasGesture) {
                    if (hasGesture && _follow) setState(() => _follow = false);
                  },
                ),
                children: [
                  appTileLayer(ref),
                  if (_selected != null && (_trail[_selected!.vehicleId]?.length ?? 0) > 1)
                    PolylineLayer(polylines: [Polyline(points: _trail[_selected!.vehicleId]!, strokeWidth: 4, color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.7))]),
                  if (_selected?.pickup != null || _selected?.destination != null)
                    MarkerLayer(markers: [
                      if (_selected!.pickup != null) Marker(point: LatLng(_selected!.pickup!.lat, _selected!.pickup!.lng), child: const Icon(Icons.trip_origin, color: Colors.blue)),
                      if (_selected!.destination != null) Marker(point: LatLng(_selected!.destination!.lat, _selected!.destination!.lng), child: const Icon(Icons.flag, color: Colors.red)),
                    ]),
                  AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, _) {
                      final t = DateTime.now();
                      return MarkerLayer(markers: [
                        for (final v in withPos)
                          Marker(
                            point: _motion[v.vehicleId]?.positionAt(t) ?? LatLng(v.lat!, v.lng!),
                            width: TruckMarker.size,
                            height: TruckMarker.size,
                            child: GestureDetector(
                              onTap: () => _select(v),
                              child: TruckMarker(
                                key: Key('truck-${v.vehicleId}'),
                                color: _color(v.signalAt(now)),
                                live: v.signalAt(now) == SignalState.live,
                                pulse: _pulse.value,
                                heading: _motion[v.vehicleId]?.heading,
                                selected: _selected?.vehicleId == v.vehicleId,
                                label: '${v.registration}, ${v.signalAt(now).name}',
                              ),
                            ),
                          ),
                      ]);
                    },
                  ),
                ],
              ),
              if (_selected != null)
                Positioned(
                  left: 12, right: 12, bottom: 12,
                  child: _VehicleSheet(
                    v: _fleet[_selected!.vehicleId]!, now: now, color: _color, following: _follow,
                    onFollow: () {
                      final v = _fleet[_selected!.vehicleId]!;
                      setState(() => _follow = !_follow);
                      if (_follow && v.lat != null) _map.move(LatLng(v.lat!, v.lng!), _map.camera.zoom);
                    },
                    onShare: () => showShareLiveSheet(context, vehicleId: _selected!.vehicleId, title: '${_selected!.registration} · ${_selected!.name}'),
                    onClose: () => setState(() { _selected = null; _follow = false; }),
                  ),
                ),
            ]),
    );
  }
}

class _VehicleSheet extends StatelessWidget {
  const _VehicleSheet({required this.v, required this.now, required this.color, required this.following, required this.onFollow, required this.onShare, required this.onClose});
  final FleetVehicle v;
  final DateTime now;
  final Color Function(SignalState) color;
  final bool following;
  final VoidCallback onFollow, onShare, onClose;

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
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.tonalIcon(key: const Key('follow'), onPressed: onFollow, icon: Icon(following ? Icons.gps_fixed : Icons.gps_not_fixed), label: Text(following ? 'Following' : 'Follow')),
            OutlinedButton.icon(key: const Key('share-live'), onPressed: onShare, icon: const Icon(Icons.share_location), label: const Text('Share live')),
            TextButton(onPressed: onClose, child: const Text('Close')),
          ]),
        ]),
      ),
    );
  }
}
