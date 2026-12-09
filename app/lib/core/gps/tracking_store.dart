import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Fix 11 — the job whose truck location this phone is sharing. `running` is false when it is stored
/// but the phone could not restart it (location permission off after a reboot, GPS switched off).
typedef ActiveTracking = ({String sessionId, String jobId, String jobNumber, bool running});

/// Fix 11 — survives log-out and app restarts: which job is being shared, and each GPS session's
/// upload token (secure storage, like the login tokens). Points are sent with the session's token,
/// not with whoever is logged in, so a driver's track can never be written as another user.
class TrackingStore {
  TrackingStore([FlutterSecureStorage? s]) : _s = s ?? const FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  final FlutterSecureStorage _s;
  static const _active = 'gps_active_session';
  static const _tokens = 'gps_upload_tokens';
  static const _keepDays = 3; // late offline points can still be sent this long

  Future<({String sessionId, String jobId, String jobNumber})?> active() async {
    final raw = await _s.read(key: _active);
    if (raw == null) return null;
    final m = (jsonDecode(raw) as Map).cast<String, dynamic>();
    return (sessionId: m['sessionId'] as String, jobId: m['jobId'] as String, jobNumber: m['jobNumber'] as String);
  }

  Future<void> setActive({required String sessionId, required String jobId, required String jobNumber}) =>
      _s.write(key: _active, value: jsonEncode({'sessionId': sessionId, 'jobId': jobId, 'jobNumber': jobNumber}));

  Future<void> clearActive() => _s.delete(key: _active);

  Future<Map<String, dynamic>> _all() async {
    final raw = await _s.read(key: _tokens);
    return raw == null ? <String, dynamic>{} : (jsonDecode(raw) as Map).cast<String, dynamic>();
  }

  Future<String?> tokenFor(String sessionId) async => ((await _all())[sessionId] as Map?)?['t'] as String?;

  Future<void> saveToken(String sessionId, String token) async {
    final all = await _all();
    final cutoff = DateTime.now().subtract(const Duration(days: _keepDays));
    all.removeWhere((_, v) => DateTime.tryParse((v as Map)['at'] as String? ?? '')?.isBefore(cutoff) ?? true);
    all[sessionId] = {'t': token, 'at': DateTime.now().toIso8601String()};
    await _s.write(key: _tokens, value: jsonEncode(all));
  }

  Future<void> forgetToken(String sessionId) async {
    final all = await _all()..remove(sessionId);
    await _s.write(key: _tokens, value: jsonEncode(all));
  }
}

/// Tests / previews.
class MemoryTrackingStore extends TrackingStore {
  ({String sessionId, String jobId, String jobNumber})? _a;
  final tokens = <String, String>{};
  @override
  Future<({String sessionId, String jobId, String jobNumber})?> active() async => _a;
  @override
  Future<void> setActive({required String sessionId, required String jobId, required String jobNumber}) async => _a = (sessionId: sessionId, jobId: jobId, jobNumber: jobNumber);
  @override
  Future<void> clearActive() async => _a = null;
  @override
  Future<String?> tokenFor(String sessionId) async => tokens[sessionId];
  @override
  Future<void> saveToken(String sessionId, String token) async => tokens[sessionId] = token;
  @override
  Future<void> forgetToken(String sessionId) async => tokens.remove(sessionId);
}
