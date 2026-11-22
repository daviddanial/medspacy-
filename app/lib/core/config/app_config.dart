/// Build-time configuration. Nothing secret lives here — the app only knows the API URL.
///
///   flutter run  --flavor dev  --dart-define=API_BASE_URL=http://10.0.2.2:8080 --dart-define=ENV=dev
///   flutter build apk --release --dart-define=API_BASE_URL=https://api.example.com --dart-define=ENV=prod
enum AppEnv { dev, staging, prod }

enum BackendKind { restPostgres, firebase }

class AppConfig {
  const AppConfig({required this.env, required this.apiBaseUrl, required this.backend});

  final AppEnv env;
  final String apiBaseUrl;
  final BackendKind backend;

  static AppConfig fromEnvironment() {
    const envName = String.fromEnvironment('ENV', defaultValue: 'dev');
    const url = String.fromEnvironment('API_BASE_URL');
    const backend = String.fromEnvironment('BACKEND', defaultValue: 'rest');
    final env = AppEnv.values.firstWhere((e) => e.name == envName, orElse: () => AppEnv.dev);
    if (url.isEmpty) {
      throw StateError('API_BASE_URL must be provided with --dart-define');
    }
    if (env == AppEnv.prod && (url.contains('localhost') || url.contains('10.0.2.2') || !url.startsWith('https://'))) {
      throw StateError('Production builds require an https API_BASE_URL that is not localhost');
    }
    return AppConfig(
      env: env,
      apiBaseUrl: url,
      backend: backend == 'firebase' ? BackendKind.firebase : BackendKind.restPostgres,
    );
  }
}
