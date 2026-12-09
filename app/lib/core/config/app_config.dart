/// Build-time configuration. Nothing secret lives here — the app only knows the API URL.
///
///   flutter run  --flavor dev  --dart-define=API_BASE_URL=http://10.0.2.2:8080 --dart-define=ENV=dev
///   flutter build web --release --base-href /app/ --dart-define=ENV=prod      (Fix 12: no URL needed —
///       the web app is served by the API server itself, so it talks to the address it was opened from)
import 'package:flutter/foundation.dart' show kIsWeb;

enum AppEnv { dev, staging, prod }

enum BackendKind { restPostgres, firebase }

class AppConfig {
  const AppConfig({required this.env, required this.apiBaseUrl, required this.backend});

  final AppEnv env;
  final String apiBaseUrl;
  final BackendKind backend;

  static AppConfig fromEnvironment() {
    const envName = String.fromEnvironment('ENV', defaultValue: 'dev');
    // Safe production default so an Xcode Archive (which does not pass --dart-define)
    // still opens the right server. The Android build overrides this with --dart-define.
    const defaultApiBaseUrl = 'https://moving-api.13.140.56.88.sslip.io';
    const explicitUrl = String.fromEnvironment('API_BASE_URL');
    // Fix 12: the web app is served by the API server (https://<server>/app/) → same address, no CORS.
    final url = explicitUrl.isNotEmpty ? explicitUrl : (kIsWeb ? Uri.base.origin : defaultApiBaseUrl);
    const backend = String.fromEnvironment('BACKEND', defaultValue: 'rest');
    final env = AppEnv.values.firstWhere((e) => e.name == envName, orElse: () => AppEnv.dev);
    if (url.isEmpty) {
      throw StateError('API_BASE_URL must be provided with --dart-define');
    }
    // Fix 12: a browser on the server itself (http://localhost) is a secure context, so the web app may be
    // tested there; every other address must be https (iPhone Safari only shares location over https).
    final webLocalTest = kIsWeb && url == Uri.base.origin && (Uri.base.host == 'localhost' || Uri.base.host == '127.0.0.1');
    if (env == AppEnv.prod && !webLocalTest && (url.contains('localhost') || url.contains('10.0.2.2') || !url.startsWith('https://'))) {
      throw StateError(kIsWeb
          ? 'Open this app with https:// (the address must have a TLS certificate).'
          : 'Production builds require an https API_BASE_URL that is not localhost');
    }
    return AppConfig(
      env: env,
      apiBaseUrl: url,
      backend: backend == 'firebase' ? BackendKind.firebase : BackendKind.restPostgres,
    );
  }
}
