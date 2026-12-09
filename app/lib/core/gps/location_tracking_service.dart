import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import '../offline/outbox.dart';
import '../web/screen_wake.dart';
import 'tracking_store.dart';

enum TrackingStatus { off, active, permissionDenied, serviceDisabled, batteryRestricted }

/// Driver-phone GPS. Runs as an Android FOREGROUND SERVICE with a persistent notification
/// (geolocator's foregroundNotificationConfig), so the driver always sees that tracking is on.
/// Points are buffered and written to the outbox in batches => offline-safe, deduped server-side.
///
/// Fix 11: sharing belongs to the JOB, not to the login. It keeps running after the driver logs out
/// (the notification stays visible) and restarts when the app is opened again, until the job is
/// finished or the driver turns it off. Points are uploaded with the GPS session's own token.
class LocationTrackingService {
  LocationTrackingService(this._outbox, [TrackingStore? store]) : store = store ?? TrackingStore();

  final Outbox _outbox;
  final TrackingStore store;
  final _status = StreamController<TrackingStatus>.broadcast();
  final _active = StreamController<ActiveTracking?>.broadcast();
  StreamSubscription<Position>? _sub;
  Timer? _flushTimer;
  final List<Map<String, dynamic>> _buffer = [];
  String? _sessionId;
  bool _viaToken = false;
  ActiveTracking? _current;
  static const _uuid = Uuid();

  Stream<TrackingStatus> get status => _status.stream;

  /// The job whose truck location is being shared (null = none). Starts with the current value.
  ActiveTracking? get current => _current;
  Stream<ActiveTracking?> get changes async* {
    yield _current;
    yield* _active.stream;
  }

  void _set(ActiveTracking? a) {
    _current = a;
    _active.add(a);
  }

  /// Call only after the driver has seen the tracking notice (consent is sent to the server).
  Future<TrackingStatus> ensurePermissions() async {
    if (!await Geolocator.isLocationServiceEnabled()) return TrackingStatus.serviceDisabled;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) return TrackingStatus.permissionDenied;
    // Fix 12: in the web app the browser asks once ("Allow location"); there is no background
    // permission, notification or battery setting to ask for.
    if (kIsWeb) return TrackingStatus.active;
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

  /// [uploadToken] comes from `POST /gps/sessions` (server ≥ v1.12). Without it (older server) the
  /// points are sent with the driver's login as before, and stop arriving when he logs out.
  Future<void> start({required String sessionId, String? uploadToken, String? jobId, String? jobNumber, int intervalSeconds = 15, int distanceFilterM = 25}) async {
    await stop();
    if (uploadToken != null) await store.saveToken(sessionId, uploadToken);
    if (uploadToken != null && jobId != null) await store.setActive(sessionId: sessionId, jobId: jobId, jobNumber: jobNumber ?? '');
    _listen(sessionId, viaToken: uploadToken != null, intervalSeconds: intervalSeconds, distanceFilterM: distanceFilterM, jobNumber: jobNumber);
    if (jobId != null) _set((sessionId: sessionId, jobId: jobId, jobNumber: jobNumber ?? '', running: true));
  }

  /// App start: continue sharing the job that was being shared (after a log-out, a crash or a
  /// reboot). If location is not allowed any more it stays stored with running = false, so the
  /// driver's screen shows "Location is not shared — Share location".
  Future<void> resume() async {
    final a = await store.active();
    if (a == null || _sub != null) return;
    var ok = false;
    try {
      final p = await Geolocator.checkPermission();
      ok = await Geolocator.isLocationServiceEnabled() && (p == LocationPermission.always || p == LocationPermission.whileInUse);
    } catch (_) {}
    if (ok) _listen(a.sessionId, viaToken: true, jobNumber: a.jobNumber);
    _set((sessionId: a.sessionId, jobId: a.jobId, jobNumber: a.jobNumber, running: ok));
  }

  /// The server said this session's sharing has ended (job finished / cancelled elsewhere).
  Future<void> ended(String sessionId) async {
    await store.forgetToken(sessionId);
    if (_current?.sessionId == sessionId || _sessionId == sessionId) await stop();
  }

  void _listen(String sessionId, {required bool viaToken, int intervalSeconds = 15, int distanceFilterM = 25, String? jobNumber}) {
    _sessionId = sessionId;
    _viaToken = viaToken;
    // Fix 12: the web app uses the browser's location (it stops while the screen is locked, so the
    // screen is kept on — see screen_wake.dart). The Android app runs a foreground service.
    if (kIsWeb) unawaited(keepScreenOn(true));
    final LocationSettings settings = kIsWeb ? LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: distanceFilterM) : AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilterM,
      intervalDuration: Duration(seconds: intervalSeconds),
      foregroundNotificationConfig: ForegroundNotificationConfig(
        notificationTitle: 'Location sharing is ON',
        notificationText: 'The truck location is shared with the office until ${jobNumber == null || jobNumber.isEmpty ? 'this job' : jobNumber} is finished.',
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
    await _outbox.enqueue('GPS_BATCH', {'points': points}, sessionId: _sessionId, viaToken: _viaToken);
  }

  /// Stops sharing on this phone (job finished, or the driver turned it off). Points already
  /// collected are still sent (their token is kept for a few days).
  Future<void> stop() async {
    await _flush();
    await _sub?.cancel();
    _flushTimer?.cancel();
    _sub = null;
    _sessionId = null;
    if (kIsWeb) unawaited(keepScreenOn(false));
    await store.clearActive();
    if (_current != null) _set(null);
    _status.add(TrackingStatus.off);
  }
}
