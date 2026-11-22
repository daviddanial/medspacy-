import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Tokens live ONLY in the Android Keystore-backed secure storage. Never in SharedPreferences/SQLite.
class TokenStorage {
  TokenStorage([FlutterSecureStorage? storage])
      : _s = storage ?? const FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));

  final FlutterSecureStorage _s;
  static const _access = 'access_token';
  static const _refresh = 'refresh_token';
  static const _device = 'device_id';

  Future<String?> get accessToken => _s.read(key: _access);
  Future<String?> get refreshToken => _s.read(key: _refresh);

  Future<void> save({required String access, required String refresh}) async {
    await _s.write(key: _access, value: access);
    await _s.write(key: _refresh, value: refresh);
  }

  Future<void> clear() async {
    await _s.delete(key: _access);
    await _s.delete(key: _refresh);
  }

  Future<String?> get deviceId => _s.read(key: _device);
  Future<void> saveDeviceId(String id) => _s.write(key: _device, value: id);
}
