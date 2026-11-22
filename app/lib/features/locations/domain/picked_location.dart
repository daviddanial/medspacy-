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
  /// Address search through the backend proxy (never a key in the app). Empty list when unavailable.
  Future<List<GeoSearchResult>> search(String query, {double? nearLat, double? nearLng});
}
