import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/backend/providers.dart';
import '../../../core/geo/map_tiles.dart';
import '../../../core/theme/app_theme.dart';
import '../../gps_tracking/presentation/share_live_sheet.dart';
import '../../gps_tracking/presentation/truck_marker.dart';
import '../../moving_jobs/domain/job_status.dart';
import '../../moving_jobs/domain/moving_job.dart';
import '../domain/route_plan.dart';
import 'driver_home_screen.dart' show advanceJob, finishJob, myJobsProvider;

/// The phone's own position (overridable in tests).
typedef DriverFix = ({LatLng point, double? heading, double? accuracyM});
final driverPositionProvider = StreamProvider.autoDispose<DriverFix>((ref) async* {
  if (!await Geolocator.isLocationServiceEnabled()) throw StateError('Location is off');
  var p = await Geolocator.checkPermission();
  if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
  if (p == LocationPermission.denied || p == LocationPermission.deniedForever) throw StateError('Location permission denied');
  yield* Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5))
      .map((x) => (point: LatLng(x.latitude, x.longitude), heading: x.heading >= 0 && x.speed > 1 ? x.heading : null, accuracyM: x.accuracy));
});

/// Fix 10 — the driver's map for ONE job: his truck (live, animated), Stop 1 = pickup and Stop 2 =
/// destination exactly as the dispatcher pinned them, the road route to the next stop with distance
/// and time, and big buttons: Navigate (Google Maps turn-by-turn) · I've arrived / next step · Share live.
class JobMapScreen extends ConsumerStatefulWidget {
  const JobMapScreen({super.key, required this.job, this.launch});
  final MovingJob job;
  final Future<bool> Function(Uri)? launch; // tests
  @override
  ConsumerState<JobMapScreen> createState() => _JobMapScreenState();
}

class _JobMapScreenState extends ConsumerState<JobMapScreen> with SingleTickerProviderStateMixin {
  final _map = MapController();
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();
  TruckMotion? _motion;
  bool _follow = false; // starts on the whole-trip view; the ◎ button follows the truck
  RoadRoute? _toNext, _plan;
  LatLng? _routedFrom;
  int? _routedStop;
  bool _busy = false;

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  MovingJob get _job {
    final list = ref.watch(myJobsProvider).valueOrNull;
    return list?.where((j) => j.id == widget.job.id).firstOrNull ?? widget.job;
  }

  /// (Re)route when the next stop changes or the truck moved > 150 m from the last route.
  Future<void> _maybeRoute(LatLng? me, Stop? next, List<Stop> stops) async {
    final repo = ref.read(routeRepositoryProvider);
    if (_plan == null && stops.length == 2) {
      try {
        final p = await repo.route([stops[0].point, stops[1].point]);
        if (mounted) setState(() => _plan = p);
      } catch (_) {}
    }
    if (me == null || next == null) return;
    final moved = _routedFrom == null ? double.infinity : const Distance().as(LengthUnit.Meter, _routedFrom!, me);
    if (_routedStop == next.number && moved < 150) return;
    _routedFrom = me;
    _routedStop = next.number;
    try {
      final r = await repo.route([me, next.point]);
      if (mounted) setState(() => _toNext = r);
    } catch (_) {/* the straight dashed line below still guides */}
  }

  Future<void> _open(Uri u) async {
    final l = widget.launch ?? (Uri x) => launchUrl(x, mode: LaunchMode.externalApplication);
    await l(u);
  }

  Future<void> _step(MovingJob job) async {
    setState(() => _busy = true);
    try {
      await advanceJob(context, ref, job);
      ref.invalidate(myJobsProvider);
      _routedStop = null; // next stop may have changed → reroute
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = _job;
    final stops = stopsOf(job);
    final nextNo = nextStopNumber(job.status);
    final next = stops.where((s) => s.number == nextNo).firstOrNull;
    final fix = ref.watch(driverPositionProvider);
    final me = fix.valueOrNull;
    final now = DateTime.now();
    if (me != null) {
      if (_motion == null) {
        _motion = TruckMotion(me.point);
      } else if (_motion!.to != me.point) {
        _motion!.moveTo(me.point, now);
        if (me.heading != null) _motion!.heading = me.heading;
        if (_follow) WidgetsBinding.instance.addPostFrameCallback((_) => _map.move(me.point, _map.camera.zoom));
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeRoute(me?.point, next, stops));
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final brand = context.brand;
    final canStep = ref.watch(sessionProvider)?.can('jobs.status.update') ?? false;
    final step = job.status.nextFieldStep;
    final center = me?.point ?? next?.point ?? (stops.isNotEmpty ? stops.first.point : const LatLng(9.0192, 38.7525));

    return Scaffold(
      appBar: AppBar(title: Text(job.number), actions: [
        IconButton(key: const Key('map-share'), tooltip: 'Share live location', icon: const Icon(Icons.share_location), onPressed: () => showShareLiveSheet(context, jobId: job.id, title: job.title)),
      ]),
      body: Stack(children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(
              initialCenter: center, initialZoom: 14,
              // open showing the whole trip: my truck + stop 1 + stop 2
              initialCameraFit: [if (me != null) me.point, ...stops.map((x) => x.point)].length < 2
                  ? null
                  : CameraFit.bounds(bounds: LatLngBounds.fromPoints([if (me != null) me.point, ...stops.map((x) => x.point)]), padding: const EdgeInsets.fromLTRB(48, 170, 48, 110)),
              onPositionChanged: (_, g) {
            if (g && _follow) setState(() => _follow = false);
          }),
          children: [
            appTileLayer(ref),
            // whole trip stop 1 → stop 2 (grey), then the road to the next stop (brand colour, on top)
            if (_plan != null) PolylineLayer(polylines: [Polyline(points: _plan!.points, strokeWidth: 4, color: Colors.black38)]),
            if (me != null && next != null)
              PolylineLayer(key: const Key('route-next'), polylines: [
                Polyline(points: _toNext?.points ?? [me.point, next.point], strokeWidth: 6, color: scheme.primary.withValues(alpha: _toNext == null ? 0.5 : 0.9)),
              ]),
            MarkerLayer(markers: [
              for (final s in stops)
                Marker(
                  point: s.point, width: 44, height: 52, alignment: Alignment.topCenter,
                  child: _StopPin(number: s.number, active: s.number == nextNo, done: nextNo == null || s.number < nextNo),
                ),
            ]),
            if (me != null)
              AnimatedBuilder(
                animation: _pulse,
                builder: (_, __) => MarkerLayer(markers: [
                  Marker(
                    point: _motion?.positionAt(DateTime.now()) ?? me.point, width: TruckMarker.size, height: TruckMarker.size,
                    child: TruckMarker(key: const Key('my-truck'), color: brand.accent, live: true, pulse: _pulse.value, heading: _motion?.heading, label: 'You'),
                  ),
                ]),
              ),
          ],
        ),
        // ---- next stop card -------------------------------------------------------------------
        Positioned(
          left: 12, right: 12, top: 12,
          child: Card(
            key: const Key('next-stop-card'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: next == null
                  ? Row(children: [
                      Icon(Icons.check_circle, color: brand.income),
                      const SizedBox(width: 8),
                      Expanded(child: Text(stops.isEmpty ? 'The office has not pinned the places on the map yet' : 'All stops reached — finish the job when done', style: t.titleSmall)),
                    ])
                  : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _StopPin(number: next.number, active: true, done: false, size: 32),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Stop ${next.number} of ${stops.length} · ${next.label}', key: const Key('next-stop-title'), style: t.labelLarge?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700)),
                          Text(next.address, style: t.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                          if (next.floor != null) Text('Floor ${next.floor}${next.hasElevator ? ' · lift' : ' · no lift'}', style: t.bodySmall),
                          const SizedBox(height: 2),
                          Text(me == null ? (fix.hasError ? 'Turn on location to see your truck and the route' : 'Finding your location…') : (_toNext?.summary() ?? 'Calculating the route…'),
                              key: const Key('route-summary'), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ]),
            ),
          ),
        ),
        Positioned(
          right: 12, bottom: 150,
          child: FloatingActionButton.small(
            heroTag: 'follow', tooltip: _follow ? 'Following' : 'Follow me',
            onPressed: me == null ? null : () { setState(() => _follow = true); _map.move(me.point, _map.camera.zoom); },
            child: Icon(_follow ? Icons.gps_fixed : Icons.gps_not_fixed),
          ),
        ),
      ]),
      // ---- big buttons for driving --------------------------------------------------------------
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Row(children: [
            if (next != null)
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('navigate'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  icon: const Icon(Icons.navigation),
                  label: const Text('Navigate'),
                  // to stop 1, or to stop 2 (passing stop 1 if it is still ahead): Google Maps turn-by-turn
                  onPressed: () => _open(next.number == 1 && stops.length == 2 ? googleDirections(to: stops[1].point, via: next.point) : googleDirections(to: next.point)),
                ),
              ),
            if (next != null && canStep && step != null) const SizedBox(width: 10),
            if (canStep && step != null)
              Expanded(
                child: FilledButton.icon(
                  key: const Key('map-step'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: _busy ? null : () => step == JobStatus.completed ? finishJob(context, ref, job) : _step(job),
                  icon: Icon(step == JobStatus.arrivedAtPickup || step == JobStatus.arrivedAtDestination ? Icons.where_to_vote : (step == JobStatus.completed ? Icons.flag : Icons.arrow_forward)),
                  label: Text(switch (step) {
                    JobStatus.arrivedAtPickup => 'Arrived at stop 1',
                    JobStatus.arrivedAtDestination => 'Arrived at stop 2',
                    JobStatus.teamEnRoute => 'Start job',
                    JobStatus.completed => 'Finish job',
                    _ => step.labelEn(),
                  }),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Numbered stop pin: 1 = pickup (start), 2 = destination (end).
class _StopPin extends StatelessWidget {
  const _StopPin({required this.number, required this.active, required this.done, this.size = 40});
  final int number;
  final bool active, done;
  final double size;
  @override
  Widget build(BuildContext context) {
    final brand = context.brand;
    final color = done ? Colors.grey : (number == 1 ? brand.income : brand.expense);
    return Container(
      key: Key('stop-$number'),
      width: size, height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: active ? 3 : 2),
          boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 4, offset: Offset(0, 1))]),
      alignment: Alignment.center,
      child: done ? Icon(Icons.check, color: Colors.white, size: size * 0.55) : Text('$number', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.45)),
    );
  }
}
