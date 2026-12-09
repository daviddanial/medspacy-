enum PinSource { mapPin, searchResult, deviceGps }

extension PinSourceApi on PinSource {
  String toApi() => switch (this) {
        PinSource.mapPin => 'MAP_PIN',
        PinSource.searchResult => 'SEARCH_RESULT',
        PinSource.deviceGps => 'DEVICE_GPS',
      };
}

/// Free text (landmarks!) + a pin chosen on the map. Both are required for pickup and destination.
class PickedLocation {
  const PickedLocation({required this.addressText, required this.lat, required this.lng, required this.source, this.accuracyM, this.landmark, this.floor, this.hasElevator = false});

  final String addressText;
  final double lat;
  final double lng;
  final PinSource source;
  final double? accuracyM;
  final String? landmark;
  final int? floor;
  final bool hasElevator;

  PickedLocation copyWith({String? addressText, String? landmark, int? floor, bool? hasElevator}) => PickedLocation(
        addressText: addressText ?? this.addressText, lat: lat, lng: lng, source: source, accuracyM: accuracyM,
        landmark: landmark ?? this.landmark, floor: floor ?? this.floor, hasElevator: hasElevator ?? this.hasElevator,
      );

  Map<String, dynamic> toApi() => {
        'addressText': addressText,
        if (landmark != null && landmark!.isNotEmpty) 'landmark': landmark,
        'latitude': double.parse(lat.toStringAsFixed(6)),
        'longitude': double.parse(lng.toStringAsFixed(6)),
        'pinSource': source.toApi(),
        if (accuracyM != null) 'pinAccuracyM': accuracyM,
        if (floor != null) 'floor': floor,
        'hasElevator': hasElevator,
      };
}

class GeoSearchResult {
  const GeoSearchResult({required this.label, required this.lat, required this.lng});
  final String label;
  final double lat;
  final double lng;
}

abstract interface class GeoRepository {
  /// Address search through the backend proxy (never a key in the app).
  /// Fix 08: throws an AppFailure (e.g. "place search is not set up") instead of failing silently.
  Future<List<GeoSearchResult>> search(String query, {double? nearLat, double? nearLng});
  /// Fix 08: a pasted short map link (maps.app.goo.gl/…) → the pin it points to (server follows it).
  Future<GeoSearchResult> resolve(String text, {double? nearLat, double? nearLng});
  /// Fix 15: the address at a pin (server → OpenStreetMap). null = no address known there.
  Future<GeoSearchResult?> reverse(double lat, double lng);
}

/// Fix 15 — "Edna Mall, Cameroon Street, Bole, Addis Ababa, 1000, Ethiopia" → "Edna Mall, Cameroon Street, Bole".
/// Drops the country and postcodes, repeated parts, and keeps the first three. null when nothing useful is left.
String? shortAddress(String? label, {int parts = 3}) {
  if (label == null) return null;
  final out = <String>[];
  for (final raw in label.split(',')) {
    final x = raw.trim();
    if (x.isEmpty || RegExp(r'^\d+$').hasMatch(x) || const {'Ethiopia', 'ኢትዮጵያ'}.contains(x)) continue;
    if (out.isNotEmpty && out.last.toLowerCase() == x.toLowerCase()) continue;
    out.add(x);
    if (out.length == parts) break;
  }
  final s = out.join(', ');
  return s.length < 3 ? null : s;
}

/// Fix 15 — what goes in the Address box when no street address is known: the pin itself.
String pinAddress(double lat, double lng) => 'Pin ${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
