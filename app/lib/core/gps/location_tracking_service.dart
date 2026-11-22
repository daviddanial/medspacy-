import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import '../offline/outbox.dart';

enum TrackingStatus { off, active, permissionDenied, serviceDisabled, batteryRestricted }

/// Driver-phone GPS. Runs as an Android FOREGROUND SERVICE with a persistent notification
/// (geolocator's foregroundNotificationConfig), so the driver always sees that tracking is on.
/// Points are buffered and written to the outbox in batches => offline-safe, deduped server-side.
class LocationTrackingService {
  LocationTrackingService(this._outbox);

  final Outbox _outbox;
  final _status = StreamController<TrackingStatus>.broadcast();
  StreamSubscription<Position>? _sub;
  Timer? _flushTimer;
  final List<Map<String, dynamic>> _buffer = [];
  String? _sessionId;
  static const _uuid = Uuid();

  Stream<TrackingStatus> get status => _status.stream;

  /// Call only after the driver has seen the tracking notice (consent is sent to the server).
  Future<TrackingStatus> ensurePermissions() async {
    if (!await Geolocator.isLocationServiceEnabled()) return TrackingStatus.serviceDisabled;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) return TrackingStatus.permissionDenied;
    // Android 10+: background ("Allow all the time") must be requested separately, after foreground.
    if (p == LocationPermission.whileInUse) await Permission.locationAlways.request();
    // Android 13+: notification permission is needed for the foreground-service notification.
    await Permission.notification.request();
    // Ask to be excluded from battery optimisation, otherwise OEMs kill the service.
    if (!await Permission.ignoreBatteryOptimizations.isGranted) {
      final r = await Permission.ignoreBatteryOptimizations.request();
      if (!r.isGranted) return TrackingStatus.batteryRestricted; // still works, but warn the driver
    }
    return TrackingStatus.active;
  }

  Future<void> start({required String sessionId, int intervalSeconds = 15, int distanceFilterM = 25}) async {
    await stop();
    _sessionId = sessionId;
    final settings = AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilterM,
      intervalDuration: Duration(seconds: intervalSeconds),
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'Location sharing is ON',
        notificationText: 'Your location is shared with the office while this job is active.',
        enableWakeLock: true,
        setOngoing: true,
      ),
    );
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (pos) => _buffer.add({
        'clientPointId': _uuid.v4(),
        'lat': pos.latitude,
        'lng': pos.longitude,
        'accuracyM': pos.accuracy,
        'speedKmh': pos.speed >= 0 ? pos.speed * 3.6 : null,
        'heading': pos.heading >= 0 ? pos.heading : null,
        'altitudeM': pos.altitude,
        'isMock': pos.isMocked,
        'recordedAt': pos.timestamp.toUtc().toIso8601String(),
      }..removeWhere((_, v) => v == null)),
      onError: (Object _) => _status.add(TrackingStatus.serviceDisabled),
    );
    // Batch every 30 s into the outbox; the sync service sends them when online.
    _flushTimer = Timer.periodic(const Duration(seconds: 30), (_) => unawaited(_flush()));
    _status.add(TrackingStatus.active);
  }

  Future<void> _flush() async {
    if (_buffer.isEmpty || _sessionId == null) return;
    final points = List<Map<String, dynamic>>.of(_buffer);
    _buffer.clear();
    await _outbox.enqueue('GPS_BATCH', {'points': points}, sessionId: _sessionId);
  }

  Future<void> stop() async {
    await _flush();
    await _sub?.cancel();
    _flushTimer?.cancel();
    _sub = null;
    _sessionId = null;
    _status.add(TrackingStatus.off);
  }
}
