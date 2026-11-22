enum SignalState { live, stale, offline, noFix }

enum GpsSource { phone, device }

class FleetVehicle {
  const FleetVehicle({
    required this.vehicleId,
    required this.registration,
    required this.name,
    required this.signal,
    this.lat,
    this.lng,
    this.lastFixAt,
    this.source,
    this.driverName,
    this.jobNumber,
    this.customer,
    this.jobStatus,
    this.pickup,
    this.destination,
  });

  final String vehicleId;
  final String registration;
  final String name;
  final SignalState signal;
  final double? lat;
  final double? lng;
  final DateTime? lastFixAt;
  final GpsSource? source;
  final String? driverName;
  final String? jobNumber;
  final String? customer;
  final String? jobStatus;
  final ({double lat, double lng, String address})? pickup;
  final ({double lat, double lng, String address})? destination;

  /// Re-evaluated on the client every few seconds so a marker can never stay "LIVE" after
  /// updates stop arriving (e.g. the socket silently dropped).
  SignalState signalAt(DateTime now, {int liveSec = 120, int offlineSec = 900}) {
    if (lastFixAt == null) return SignalState.offline;
    final age = now.difference(lastFixAt!).inSeconds;
    if (age > offlineSec) return SignalState.offline;
    if (age > liveSec) return SignalState.stale;
    return signal == SignalState.noFix ? SignalState.noFix : SignalState.live;
  }

  FleetVehicle withPosition(double lat, double lng, DateTime at, GpsSource src) => FleetVehicle(
        vehicleId: vehicleId, registration: registration, name: name, signal: SignalState.live,
        lat: lat, lng: lng, lastFixAt: at, source: src, driverName: driverName, jobNumber: jobNumber,
        customer: customer, jobStatus: jobStatus, pickup: pickup, destination: destination,
      );
}

class PositionUpdate {
  const PositionUpdate({required this.vehicleId, required this.lat, required this.lng, required this.at, required this.source});
  final String vehicleId;
  final double lat;
  final double lng;
  final DateTime at;
  final GpsSource source;
}

abstract interface class GpsRepository {
  Future<List<FleetVehicle>> liveFleet();
  Stream<PositionUpdate> positions();
  Future<List<({double lat, double lng, DateTime at})>> history(String vehicleId, DateTime addisDate);
}
