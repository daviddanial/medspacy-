import 'dart:math' as math;

/// Same formula as backend/src/lib/geo.ts (distanceM).
double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLon = rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(a));
}

/// "850 m" / "2.4 km"
String formatDistance(double meters) => meters < 1000 ? '${meters.round()} m' : '${(meters / 1000).toStringAsFixed(1)} km';

/// Country box (Ethiopia by default) — mirrors backend lib/location-pin.ts.
bool insideServiceCountry(double lat, double lng) => lat >= 3.3 && lat <= 15.0 && lng >= 32.9 && lng <= 48.1;
