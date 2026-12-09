import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

/// Fix 08 (D.4) — the truck on the map should LOOK like the truck:
///  • a truck icon in a round badge (brand colour when live, grey when the signal is old)
///  • it TURNS to face the way it is driving (bearing from its last movement)
///  • it GLIDES to each new position (~1 s) instead of jumping
///  • a soft PULSE ring while the signal is live — none when stale/offline, none when the phone
///    asks for reduced motion (Settings → Accessibility → Remove animations)

/// Compass bearing in degrees (0 = north, 90 = east) from [a] to [b].
double bearingDegrees(LatLng a, LatLng b) {
  final la1 = a.latitudeInRad, la2 = b.latitudeInRad, dLon = b.longitudeInRad - a.longitudeInRad;
  final y = math.sin(dLon) * math.cos(la2);
  final x = math.cos(la1) * math.sin(la2) - math.sin(la1) * math.cos(la2) * math.cos(dLon);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// Straight-line interpolation (fine for the few metres between two GPS fixes).
LatLng lerpLatLng(LatLng a, LatLng b, double t) {
  final k = t.clamp(0.0, 1.0);
  return LatLng(a.latitude + (b.latitude - a.latitude) * k, a.longitude + (b.longitude - a.longitude) * k);
}

/// One truck's animation state: where it was, where it is going, and which way it faces.
class TruckMotion {
  TruckMotion(LatLng start) : from = start, to = start;
  LatLng from, to;
  DateTime startedAt = DateTime.fromMillisecondsSinceEpoch(0);
  double? heading; // null until it has moved
  static const glide = Duration(milliseconds: 1000);
  static const minMoveMeters = 8.0; // ignore GPS jitter for the direction

  /// A new fix arrived: start gliding from wherever the truck is drawn now.
  void moveTo(LatLng next, DateTime now) {
    final here = positionAt(now);
    if (const Distance().as(LengthUnit.Meter, here, next) >= minMoveMeters) heading = bearingDegrees(here, next);
    from = here;
    to = next;
    startedAt = now;
  }

  LatLng positionAt(DateTime now) {
    final t = now.difference(startedAt).inMilliseconds / glide.inMilliseconds;
    // ease-out so it slows into place
    final e = 1 - math.pow(1 - t.clamp(0.0, 1.0), 3).toDouble();
    return lerpLatLng(from, to, e);
  }

  bool gliding(DateTime now) => now.difference(startedAt) < glide;
}

/// The marker itself. [pulse] is 0..1 from a repeating controller (ignored when not [live]).
class TruckMarker extends StatelessWidget {
  const TruckMarker({super.key, required this.color, required this.live, required this.pulse, this.heading, this.selected = false, this.label});
  final Color color;
  final bool live, selected;
  final double pulse;
  final double? heading; // degrees, 0 = north
  final String? label; // screen readers: "AA-3-12345, live"

  static const size = 56.0;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final showPulse = live && !still;
    // Icons.local_shipping faces right (east); rotate so it faces the heading.
    final turn = heading == null ? 0.0 : (heading! - 90) * math.pi / 180;
    final flip = heading != null && heading! > 180; // keep the truck upright when driving west
    return Semantics(
      label: label,
      child: SizedBox.square(
        dimension: size,
        child: Stack(alignment: Alignment.center, children: [
          if (showPulse)
            Opacity(
              key: const Key('truck-pulse'),
              opacity: (1 - pulse) * 0.45,
              child: Container(
                width: 26 + 30 * pulse,
                height: 26 + 30 * pulse,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              ),
            ),
          Container(
            width: selected ? 38 : 34,
            height: selected ? 38 : 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              border: Border.all(color: Colors.white, width: 2.5),
              boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1))],
            ),
            child: Transform.rotate(
              key: const Key('truck-rotation'),
              angle: flip ? turn + math.pi : turn,
              child: Transform.flip(flipX: flip, child: Icon(Icons.local_shipping, size: selected ? 22 : 20, color: Colors.white)),
            ),
          ),
        ]),
      ),
    );
  }
}
