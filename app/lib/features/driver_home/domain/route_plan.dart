import 'package:latlong2/latlong.dart';

import '../../moving_jobs/domain/job_status.dart';
import '../../moving_jobs/domain/moving_job.dart';

/// Fix 10 — the driver's stops, exactly as the dispatcher pinned them (Fix 01):
///   Stop 1 = pickup (start)  ·  Stop 2 = destination (end)
class Stop {
  const Stop({required this.number, required this.label, required this.address, required this.point, this.floor, this.hasElevator = false});
  final int number; // 1 or 2
  final String label; // "Pickup" / "Destination"
  final String address;
  final LatLng point;
  final int? floor;
  final bool hasElevator;
}

List<Stop> stopsOf(MovingJob j) => [
      if (j.pickup.lat != null && j.pickup.lng != null)
        Stop(number: 1, label: 'Pickup', address: j.pickup.address, point: LatLng(j.pickup.lat!, j.pickup.lng!), floor: j.pickup.floor, hasElevator: j.pickup.hasElevator),
      if (j.destination.lat != null && j.destination.lng != null)
        Stop(number: 2, label: 'Destination', address: j.destination.address, point: LatLng(j.destination.lat!, j.destination.lng!), floor: j.destination.floor, hasElevator: j.destination.hasElevator),
    ];

/// Which stop the driver is heading to: stop 1 until "Arrived at pickup", then stop 2 until
/// "Arrived at destination", then none (all stops reached).
int? nextStopNumber(JobStatus s) {
  if (s.isClosed || s == JobStatus.pendingApproval) return null;
  if (s.index < JobStatus.arrivedAtPickup.index) return 1;
  if (s.index < JobStatus.arrivedAtDestination.index) return 2;
  return null;
}

class RoadRoute {
  const RoadRoute({required this.distanceM, required this.durationS, required this.points, required this.exact});
  final int distanceM, durationS;
  final List<LatLng> points;
  final bool exact; // false = straight-line estimate (router unreachable)

  factory RoadRoute.fromJson(Map<String, dynamic> j) => RoadRoute(
        distanceM: j['distanceM'] as int, durationS: j['durationS'] as int, exact: j['source'] == 'OSRM',
        points: [for (final p in (j['polyline'] as List)) LatLng(((p as List)[0] as num).toDouble(), (p[1] as num).toDouble())],
      );

  /// "5.2 km · 11 min" — "about" when it is a straight-line estimate.
  String summary() {
    final km = distanceM >= 1000 ? '${(distanceM / 1000).toStringAsFixed(1)} km' : '$distanceM m';
    final min = (durationS / 60).ceil();
    final t = min >= 60 ? '${min ~/ 60} h ${min % 60} min' : '$min min';
    return '${exact ? '' : 'about '}$km · $t';
  }
}

/// Google Maps turn-by-turn on the phone (free, no key). Through stop 1 when it is still ahead.
Uri googleDirections({required LatLng to, LatLng? via}) => Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${to.latitude},${to.longitude}',
      if (via != null) 'waypoints': '${via.latitude},${via.longitude}',
      'travelmode': 'driving',
    });

abstract interface class RouteRepository {
  Future<RoadRoute> route(List<LatLng> points);
}
