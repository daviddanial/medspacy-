import 'dart:async';

import 'package:dio/dio.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../../../core/api/api_exception.dart';
import '../domain/fleet.dart';

class RestGpsRepository implements GpsRepository {
  RestGpsRepository(this._dio, {required this.wsBaseUrl, required this.tokenProvider});
  final Dio _dio;
  final String wsBaseUrl;
  final Future<String?> Function() tokenProvider;

  @override
  Future<List<FleetVehicle>> liveFleet() async {
    try {
      final r = await _dio.get<List<dynamic>>('/gps/live');
      return r.data!.cast<Map<String, dynamic>>().map(_toEntity).toList();
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Stream<PositionUpdate> positions() {
    late final StreamController<PositionUpdate> c;
    io.Socket? socket;
    c = StreamController<PositionUpdate>(
      onListen: () async {
        socket = io.io('$wsBaseUrl/fleet', io.OptionBuilder().setPath('/ws').setTransports(['websocket']).setAuth({'token': await tokenProvider()}).build());
        socket!.on('position', (data) {
          final m = (data as Map).cast<String, dynamic>();
          if (m['vehicleId'] == null) return;
          c.add(PositionUpdate(
            vehicleId: m['vehicleId'] as String,
            lat: (m['lat'] as num).toDouble(),
            lng: (m['lng'] as num).toDouble(),
            at: DateTime.parse(m['recordedAt'] as String),
            source: m['source'] == 'DEVICE' ? GpsSource.device : GpsSource.phone,
          ));
        });
      },
      onCancel: () => socket?.dispose(),
    );
    return c.stream;
  }

  @override
  Future<List<({double lat, double lng, DateTime at})>> history(String vehicleId, DateTime addisDate) async {
    final d = '${addisDate.year}-${addisDate.month.toString().padLeft(2, '0')}-${addisDate.day.toString().padLeft(2, '0')}';
    final r = await _dio.get<Map<String, dynamic>>('/gps/vehicles/$vehicleId/history', queryParameters: {'date': d});
    return (r.data!['points'] as List)
        .cast<Map<String, dynamic>>()
        .map((p) => (lat: (p['lat'] as num).toDouble(), lng: (p['lng'] as num).toDouble(), at: DateTime.parse(p['recorded_at'] as String)))
        .toList();
  }

  static ({double lat, double lng, String address})? _loc(Map<String, dynamic>? m) {
    final lat = double.tryParse('${m?['latitude']}');
    final lng = double.tryParse('${m?['longitude']}');
    if (lat == null || lng == null) return null;
    return (lat: lat, lng: lng, address: (m?['addressText'] as String?) ?? '');
  }

  static FleetVehicle _toEntity(Map<String, dynamic> v) {
    final pos = (v['position'] as Map?)?.cast<String, dynamic>();
    final job = (v['job'] as Map?)?.cast<String, dynamic>();
    final driver = (v['driver'] as Map?)?.cast<String, dynamic>();
    return FleetVehicle(
      vehicleId: v['vehicleId'] as String,
      registration: v['registrationNumber'] as String,
      name: v['name'] as String,
      signal: switch (v['signal']) { 'LIVE' => SignalState.live, 'STALE' => SignalState.stale, 'NO_FIX' => SignalState.noFix, _ => SignalState.offline },
      lat: (pos?['lat'] as num?)?.toDouble(),
      lng: (pos?['lng'] as num?)?.toDouble(),
      lastFixAt: pos?['at'] == null ? null : DateTime.parse(pos!['at'] as String),
      source: pos?['source'] == 'DEVICE' ? GpsSource.device : pos?['source'] == 'PHONE' ? GpsSource.phone : null,
      driverName: driver?['fullName'] as String?,
      jobNumber: job?['number'] as String?,
      customer: job?['customer'] as String?,
      jobStatus: job?['status'] as String?,
      pickup: _loc((job?['pickup'] as Map?)?.cast<String, dynamic>()),
      destination: _loc((job?['destination'] as Map?)?.cast<String, dynamic>()),
    );
  }
}
