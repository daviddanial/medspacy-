import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/geo/geo.dart';
import 'package:moving_ops/features/completion/domain/completion.dart';
import 'package:moving_ops/features/dashboard/data/rest_dashboard_repository.dart';
import 'package:moving_ops/features/dashboard/domain/dashboard_summary.dart';
import 'package:moving_ops/features/dashboard/presentation/dashboard_screen.dart';
import 'package:moving_ops/features/locations/domain/picked_location.dart';
import 'package:moving_ops/features/locations/presentation/location_field.dart';
import 'package:moving_ops/features/locations/presentation/location_picker_screen.dart';
import 'package:moving_ops/l10n/app_localizations.dart';

Map<String, dynamic> _ops({int inProgress = 3, int awaiting = 2}) => {
      'jobs': {
        'scheduledToday': {'count': 4, 'list': {'scheduledFrom': '2026-11-19T21:00:00.000Z', 'scheduledTo': '2026-11-20T21:00:00.000Z', 'excludeCancelled': true}},
        'waitingToStart': {'count': 5, 'list': {'bucket': 'SCHEDULED'}},
        'lateToStart': {'count': 1, 'list': {'bucket': 'SCHEDULED', 'scheduledTo': '2026-11-20T05:30:00.000Z'}},
        'inProgress': {'count': inProgress, 'list': {'bucket': 'IN_PROGRESS'}},
        'awaitingConfirmation': {'count': awaiting, 'oldestWaitingMinutes': 42, 'list': {'bucket': 'AWAITING_CONFIRMATION'}},
        'missingMapPins': {'count': 0, 'list': {'missingPins': true}},
      },
      'upcomingBookings': {'count': 7, 'next': null},
      'completedMoves': {
        'thisMonth': {'count': 12, 'list': {'bucket': 'COMPLETED'}},
        'today': {'count': 1, 'list': {'bucket': 'COMPLETED'}},
        'yesterday': {'count': 2, 'list': {'bucket': 'COMPLETED'}},
      },
      'gps': {'vehiclesLive': 2, 'inProgressWithoutGps': 1},
    };

const _finance = {
  'dailyExpenses': {'total': '2500.25'},
  'monthlyExpenses': {'total': '26880.00', 'salaries': '8880.00'},
  'profitLoss': {'revenue': '20000.00', 'cashReceived': '5000.00', 'totalExpenses': '29380.25', 'netProfit': '-9380.25', 'isLoss': true},
  'expensesPendingApproval': 3,
  'receivables': {'total': '15000.00', 'count': 1},
};

class _FakeDashboard implements DashboardRepository {
  _FakeDashboard(this.json);
  final Map<String, dynamic> json;
  @override
  Future<DashboardSummary> load() async => RestDashboardRepository.fromJson(json);
}

Widget _app(Map<String, dynamic> json) => ProviderScope(
      overrides: [dashboardRepositoryProvider.overrideWithValue(_FakeDashboard(json))],
      child: const MaterialApp(
        locale: Locale('en'),
        supportedLocales: [Locale('en'), Locale('am')],
        localizationsDelegates: [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: DashboardScreen(),
      ),
    );

void main() {
  group('dashboard', () {
    test('counters keep the list filter that opens them', () {
      final d = RestDashboardRepository.fromJson({'operations': _ops()});
      expect(d.operations.inProgress.count, 3);
      expect(d.operations.inProgress.listQuery, {'bucket': 'IN_PROGRESS'});
      expect(d.operations.awaitingConfirmation.count, 2);
      expect(d.finance, isNull);
    });

    testWidgets('dispatcher (no finance block) sees jobs, never money cards', (t) async {
      await t.pumpWidget(_app({'operations': _ops()}));
      await t.pumpAndSettle();
      expect(find.text('3 In progress'), findsOneWidget);
      expect(find.textContaining('Awaiting confirmation'), findsOneWidget);
      expect(find.text('Profit & Loss'), findsNothing);
      expect(find.text('Daily Expenses'), findsNothing);
      expect(find.text('Monthly Expenses'), findsNothing);
      expect(find.textContaining('ETB'), findsNothing);
    });

    testWidgets('admin (finance block present) also sees money cards', (t) async {
      await t.pumpWidget(_app({'operations': _ops(), 'finance': _finance}));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('Profit & Loss'), 300);
      expect(find.text('Profit & Loss'), findsOneWidget);
      expect(find.text('-9,380.25 ETB'), findsWidgets);
    });
  });

  group('locations', () {
    test('picker requires a placed pin, an address and a pin inside the country', () {
      expect(pickerProblem(address: 'Bole', placed: false, lat: 9.01, lng: 38.76), contains('Place the pin'));
      expect(pickerProblem(address: ' ', placed: true, lat: 9.01, lng: 38.76), contains('address'));
      expect(pickerProblem(address: 'Bole', placed: true, lat: 51.5, lng: -0.1), contains('outside'));
      expect(pickerProblem(address: 'Bole, Edna Mall', placed: true, lat: 9.01, lng: 38.76), isNull);
    });

    test('form field: free text alone is not enough', () {
      expect(locationFieldError(null), contains('map'));
      const p = PickedLocation(addressText: 'Meskel Square', lat: 9.0107, lng: 38.7613, source: PinSource.mapPin);
      expect(locationFieldError(p), isNull);
      expect(p.toApi()['pinSource'], 'MAP_PIN');
      expect(p.toApi()['latitude'], 9.0107);
    });

    test('distance matches the backend formula', () {
      final m = distanceMeters(9.0107, 38.7613, 9.03, 38.74);
      expect(m, closeTo(3150, 60));
      expect(formatDistance(3140), '3.1 km');
      expect(formatDistance(250), '250 m');
    });
  });

  group('confirmation rules (mirror of the server)', () {
    test('map match only with clean evidence', () {
      expect(confirmationProblem(flags: const [], method: ConfirmationMethod.mapLocationMatch, notes: '', calledNumber: '', hasPhotos: false), isNull);
      expect(confirmationProblem(flags: const ['FAR_FROM_DESTINATION'], method: ConfirmationMethod.mapLocationMatch, notes: '', calledNumber: '', hasPhotos: false), contains('does not prove'));
    });
    test('phone call needs the number; driver call with flags needs a note', () {
      expect(confirmationProblem(flags: const ['FAR_FROM_DESTINATION'], method: ConfirmationMethod.phoneCallCustomer, notes: '', calledNumber: '', hasPhotos: false), contains('number'));
      expect(confirmationProblem(flags: const ['FAR_FROM_DESTINATION'], method: ConfirmationMethod.phoneCallCustomer, notes: '', calledNumber: '+251911111111', hasPhotos: false), isNull);
      expect(confirmationProblem(flags: const ['NO_GPS_FIX'], method: ConfirmationMethod.phoneCallDriver, notes: 'ok', calledNumber: '0911000001', hasPhotos: false), contains('Explain'));
      expect(confirmationProblem(flags: const [], method: null, notes: '', calledNumber: '', hasPhotos: false), contains('Choose'));
    });
  });
}
