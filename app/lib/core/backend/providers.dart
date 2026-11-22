import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/authentication/data/rest_auth_repository.dart';
import '../../features/completion/data/rest_completion_repository.dart';
import '../../features/completion/domain/completion.dart';
import '../../features/locations/data/rest_geo_repository.dart';
import '../../features/locations/domain/picked_location.dart';
import '../../features/authentication/domain/session.dart';
import '../../features/dashboard/data/rest_dashboard_repository.dart';
import '../../features/dashboard/domain/dashboard_summary.dart';
import '../../features/gps_tracking/data/rest_gps_repository.dart';
import '../../features/gps_tracking/domain/fleet.dart';
import '../../features/moving_jobs/data/rest_job_repository.dart';
import '../../features/moving_jobs/domain/job_repository.dart';
import '../api/api_client.dart';
import '../auth/token_storage.dart';
import '../config/app_config.dart';
import '../gps/location_tracking_service.dart';
import '../offline/outbox.dart';

/// THE backend switch. Presentation code depends only on the abstract repositories below.
/// Adding Firebase = implementing Firebase*Repository classes and adding one `case` per provider.
final appConfigProvider = Provider<AppConfig>((_) => throw UnimplementedError('overridden in main()'));
final outboxProvider = Provider<Outbox>((_) => throw UnimplementedError('overridden in main()'));

final tokenStorageProvider = Provider<TokenStorage>((_) => TokenStorage());

final sessionProvider = StateProvider<UserSession?>((_) => null);

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(
      baseUrl: ref.watch(appConfigProvider).apiBaseUrl,
      tokens: ref.watch(tokenStorageProvider),
      onSessionExpired: () => ref.read(sessionProvider.notifier).state = null,
    ));

T _unsupported<T>() => throw UnsupportedError('Firebase repositories are implemented in the migration phase');

final authRepositoryProvider = Provider<AuthRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestAuthRepository(ref.watch(apiClientProvider).dio, ref.watch(tokenStorageProvider)),
      BackendKind.firebase => _unsupported(),
    });

final jobRepositoryProvider = Provider<JobRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestJobRepository(ref.watch(apiClientProvider).dio, ref.watch(outboxProvider)),
      BackendKind.firebase => _unsupported(),
    });

final dashboardRepositoryProvider = Provider<DashboardRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestDashboardRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

final gpsRepositoryProvider = Provider<GpsRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestGpsRepository(
          ref.watch(apiClientProvider).dio,
          wsBaseUrl: ref.watch(appConfigProvider).apiBaseUrl,
          tokenProvider: () => ref.read(tokenStorageProvider).accessToken,
        ),
      BackendKind.firebase => _unsupported(),
    });

final completionRepositoryProvider = Provider<CompletionRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestCompletionRepository(ref.watch(apiClientProvider).dio, ref.watch(outboxProvider)),
      BackendKind.firebase => _unsupported(),
    });

final geoRepositoryProvider = Provider<GeoRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestGeoRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

final locationTrackingProvider = Provider<LocationTrackingService>((ref) => LocationTrackingService(ref.watch(outboxProvider)));

final pendingSyncCountProvider = StreamProvider<int>((ref) => ref.watch(outboxProvider).pendingCount);
