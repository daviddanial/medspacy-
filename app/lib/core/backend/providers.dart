import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/appointments/data/rest_appointment_edit_repository.dart';
import '../../features/appointments/data/rest_booking_repository.dart';
import '../../features/appointments/domain/appointment_edit.dart';
import '../../features/appointments/domain/booking.dart';
import '../../features/authentication/data/rest_auth_repository.dart';
import '../../features/booking_calendar/data/rest_availability_repository.dart';
import '../../features/booking_calendar/domain/availability.dart';
import '../../features/ledger/data/rest_ledger_forms_repository.dart';
import '../../features/ledger/data/rest_ledger_repository.dart';
import '../../features/ledger/domain/ledger_forms.dart';
import '../../features/ledger/domain/ledger.dart';
import '../../features/reports/data/rest_breakdown_repository.dart';
import '../../features/reports/data/rest_period_report_repository.dart';
import '../../features/reports/domain/breakdown.dart';
import '../../features/task_logs/data/task_log_repository.dart';
import '../../features/task_logs/domain/task_log.dart';
import '../../features/reports/data/rest_profit_loss_repository.dart';
import '../../features/reports/domain/profit_loss.dart';
import '../../features/reports/domain/period_report.dart';
import '../../features/completion/data/rest_completion_repository.dart';
import '../../features/completion/domain/completion.dart';
import '../../features/locations/data/rest_geo_repository.dart';
import '../../features/locations/domain/picked_location.dart';
import '../../features/authentication/domain/session.dart';
import '../../features/dashboard/data/rest_dashboard_repository.dart';
import '../../features/dashboard/domain/dashboard_summary.dart';
import '../../features/driver_home/data/rest_driver_offer_repository.dart';
import '../../features/driver_home/data/rest_route_repository.dart';
import '../../features/driver_home/domain/driver_offer.dart';
import '../../features/driver_home/domain/route_plan.dart';
import '../../features/gps_tracking/data/rest_gps_repository.dart';
import '../../features/gps_tracking/data/rest_live_share_repository.dart';
import '../../features/gps_tracking/domain/live_share.dart';
import '../../features/gps_tracking/domain/fleet.dart';
import '../../features/moving_jobs/data/rest_job_repository.dart';
import '../../features/moving_jobs/domain/job_repository.dart';
import '../api/api_client.dart';
import '../auth/token_storage.dart';
import '../config/app_config.dart';
import '../gps/location_tracking_service.dart';
import '../gps/tracking_store.dart';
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

/// Fix 03 — vehicle × morning/afternoon availability (booking calendar).
final availabilityRepositoryProvider = Provider<AvailabilityRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestAvailabilityRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 04 — Reports by day / week / month / year.
final periodReportRepositoryProvider = Provider<PeriodReportRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestPeriodReportRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 05 — detailed Profit & Loss for any day / week / month / year.
final profitLossRepositoryProvider = Provider<ProfitLossRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestProfitLossRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 05 — New booking screen (customers + slot reservation).
final bookingRepositoryProvider = Provider<BookingRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestBookingRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 05 — Ledger (cash in / cash out per month). Was a throwing placeholder in v1.6.
final ledgerRepositoryProvider = Provider<LedgerRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestLedgerRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 05 — optional crew task times (writes go through the outbox).
final taskLogRepositoryProvider = Provider<TaskLogRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestTaskLogRepository(ref.watch(apiClientProvider).dio, ref.watch(outboxProvider)),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 07 — + Income / + Expense forms and receipt photos.
final ledgerFormsRepositoryProvider = Provider<LedgerFormsRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestLedgerFormsRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 08 — Telegram-style live location links.
final liveShareRepositoryProvider = Provider<LiveShareRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestLiveShareRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 08 — category / subcategory breakdown under Reports.
final breakdownRepositoryProvider = Provider<BreakdownRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestBreakdownRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 10 — road route for the driver's map (OSRM through the server; straight line if unreachable).
final routeRepositoryProvider = Provider<RouteRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestRouteRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 13 — bookings offered to every driver (first to accept takes it).
/// Fix 14 — the office edits / deletes a booking.
final appointmentEditRepositoryProvider = Provider<AppointmentEditRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestAppointmentEditRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

final driverOfferRepositoryProvider = Provider<DriverOfferRepository>((ref) => switch (ref.watch(appConfigProvider).backend) {
      BackendKind.restPostgres => RestDriverOfferRepository(ref.watch(apiClientProvider).dio),
      BackendKind.firebase => _unsupported(),
    });

/// Fix 11: which job's truck location this phone shares + the GPS upload tokens (secure storage).
final trackingStoreProvider = Provider<TrackingStore>((_) => TrackingStore());
final locationTrackingProvider = Provider<LocationTrackingService>((ref) => LocationTrackingService(ref.watch(outboxProvider), ref.watch(trackingStoreProvider)));
/// Fix 11: null = this phone shares no truck location right now.
final activeTrackingProvider = StreamProvider<ActiveTracking?>((ref) => ref.watch(locationTrackingProvider).changes);

final pendingSyncCountProvider = StreamProvider<int>((ref) => ref.watch(outboxProvider).pendingCount);
