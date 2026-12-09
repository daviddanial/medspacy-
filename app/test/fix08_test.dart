import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/api/api_exception.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/geo/map_link.dart';
import 'package:moving_ops/core/money/money.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/booking_calendar/domain/availability.dart';
import 'package:moving_ops/features/gps_tracking/domain/live_share.dart';
import 'package:latlong2/latlong.dart';
import 'package:moving_ops/features/gps_tracking/presentation/share_live_sheet.dart';
import 'package:moving_ops/features/gps_tracking/presentation/truck_marker.dart';
import 'package:moving_ops/features/locations/domain/picked_location.dart';
import 'package:moving_ops/features/locations/presentation/location_picker_screen.dart';
import 'package:moving_ops/features/reports/domain/breakdown.dart';
import 'package:moving_ops/features/reports/domain/period_report.dart';
import 'package:moving_ops/features/reports/presentation/reports_screen.dart';

final today = DateTime.utc(2026, 11, 23);

// ----------------------------------------------------------------------------------- fakes
class FakeReports implements PeriodReportRepository {
  final calls = <ReportQuery>[];
  @override
  Future<PeriodReport> load(ReportQuery q, {String locale = 'en'}) async {
    calls.add(q);
    return PeriodReport(label: 'Period of ${ymd(q.anchor)}', total: Money.parse('23800'), previousTotal: Money.parse('1000'), count: 6, changePct: '10.0',
        byCategory: [CategoryTotal(code: 'LABOR', label: 'Labor', total: Money.parse('1500'), count: 1, share: 6)],
        series: [for (var i = 0; i < 3; i++) SeriesPoint(key: 'k$i', short: '$i', start: q.anchor, income: Money.parse('1'), expense: Money.parse('1'), selected: i == 2)]);
  }
}

Map<String, dynamic> breakdownJson() => {
      'total': '23800.00',
      'bars': [for (final m in ['Sep', 'Oct', 'Nov']) {'key': m, 'short': {'en': m}, 'label': {'en': '$m 2026'}, 'selected': m == 'Nov'}],
      'categories': [
        {'code': 'CREW', 'label': 'Crew & labour', 'slot': 0, 'total': '2000.00', 'share': 8.4, 'count': 2, 'series': ['300.00', '0.00', '2000.00'], 'subcategories': [
          {'code': 'LABOR', 'label': 'Labor', 'slot': 0, 'total': '1500.00', 'share': 6.3, 'count': 1, 'series': ['300.00', '0.00', '1500.00']},
          {'code': 'PACKERS', 'label': 'Packers', 'slot': 1, 'total': '500.00', 'share': 2.1, 'count': 1, 'series': ['0.00', '0.00', '500.00']},
        ]},
        {'code': 'FUEL', 'label': 'Fuel', 'slot': 1, 'total': '800.00', 'share': 3.4, 'count': 1, 'series': ['0.00', '900.00', '800.00'], 'subcategories': [
          {'code': 'FUEL_DAILY', 'label': 'Fuel (job)', 'slot': 0, 'total': '800.00', 'share': 3.4, 'count': 1, 'series': ['0.00', '900.00', '800.00']},
        ]},
        {'code': 'SALARIES', 'label': 'Salaries', 'slot': 4, 'total': '6000.00', 'share': 25.2, 'count': 1, 'series': ['0.00', '0.00', '6000.00'], 'subcategories': [
          {'code': 'SALARY_DRIVER', 'label': 'Salary · Driver', 'slot': 0, 'total': '6000.00', 'share': 25.2, 'count': 1, 'series': ['0.00', '0.00', '6000.00']},
        ]},
        {'code': 'RENT_OFFICE', 'label': 'Rent, tax & office', 'slot': 5, 'total': '15000.00', 'share': 63.0, 'count': 1, 'series': ['0.00', '0.00', '15000.00'], 'subcategories': [
          {'code': 'HOUSE_RENT', 'label': 'House rent', 'slot': 0, 'total': '15000.00', 'share': 63.0, 'count': 1, 'series': ['0.00', '0.00', '15000.00']},
        ]},
      ],
    };

class FakeBreakdown implements BreakdownRepository {
  final asked = <(String, String)>[];
  @override
  Future<Breakdown> load(ReportQuery q, {String locale = 'en'}) async => Breakdown.fromJson(breakdownJson());
  @override
  Future<List<BreakdownEntry>> entries(ReportQuery q, {required String category, required String subcategory}) async {
    asked.add((category, subcategory));
    return [BreakdownEntry(date: DateTime.utc(2026, 11, 3), title: 'Abebe', reference: 'EXP-000012 · JOB-000003', amount: Money.parse('1500'))];
  }
}

class FakeGeo implements GeoRepository {
  final resolved = <String>[];
  bool searchDisabled = false;
  @override
  Future<List<GeoSearchResult>> search(String query, {double? nearLat, double? nearLng}) async {
    if (searchDisabled) throw const ServerFailure('Place search is not set up on the server. Paste a map link or coordinates, or move the map.');
    return [const GeoSearchResult(label: 'Edna Mall, Bole, Addis Ababa', lat: 8.9955, lng: 38.7895)];
  }

  @override
  Future<GeoSearchResult?> reverse(double lat, double lng) async => GeoSearchResult(label: 'Bole, Addis Ababa, Ethiopia', lat: lat, lng: lng); // Fix 15

  @override
  Future<GeoSearchResult> resolve(String text, {double? nearLat, double? nearLng}) async {
    resolved.add(text);
    return const GeoSearchResult(label: 'From the map link', lat: 8.99552, lng: 38.78947);
  }
}

class FakeShares implements LiveShareRepository {
  final created = <(String?, String?, ShareLength)>[];
  final stopped = <String>[];
  @override
  Future<LiveShareLink> create({String? vehicleId, String? jobId, ShareLength length = ShareLength.hour1}) async {
    created.add((vehicleId, jobId, length));
    return LiveShareLink(id: 's1', url: 'https://ops.example.et/t/${'a' * 43}', expiresAt: DateTime.utc(2026, 11, 23, 12));
  }

  @override
  Future<void> stop(String id) async => stopped.add(id);
}

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 2376);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
}

Widget reportsHost(FakeReports r, FakeBreakdown b, {MediaQueryData? mq}) {
  Widget screen = ReportsScreen(today: today, initialKind: ReportKind.expense);
  if (mq != null) screen = MediaQuery(data: mq, child: screen);
  return ProviderScope(overrides: [periodReportRepositoryProvider.overrideWithValue(r), breakdownRepositoryProvider.overrideWithValue(b)], child: MaterialApp(theme: buildTheme(), home: screen));
}

void main() {
  group('paste a location (same rules as the server)', () {
    void near(MapPoint? p, double lat, double lng) {
      expect(p, isNotNull);
      expect(p!.lat, closeTo(lat, 1e-4));
      expect(p.lng, closeTo(lng, 1e-4));
    }

    test('coordinates, DMS, geo:', () {
      near(parseMapInput('8.995082, 38.753948'), 8.995082, 38.753948);
      near(parseMapInput(r'''8°59'42.3"N 38°45'14.2"E'''), 8.995083, 38.753944);
      near(parseMapInput('geo:8.995,38.754?q=8.995,38.754(Home)'), 8.995, 38.754);
      expect(parseMapInput('call me 0911223344'), isNull);
    });
    test('Telegram / Google / Apple / OSM / Waze links', () {
      final tg = parseMapInput('https://maps.google.com/maps?q=8.995082,38.753948&ll=8.995082,38.753948&z=16')!;
      expect([tg.lat, tg.source], [8.995082, MapInputSource.google]);
      near(parseMapInput('https://www.google.com/maps/place/Edna+Mall/@8.9963,38.7889,17z/data=!3m1!4b1!4m6!3m5!8m2!3d8.99552!4d38.78947'), 8.99552, 38.78947);
      near(parseMapInput('https://www.google.com/maps/search/8.995082,+38.753948'), 8.995082, 38.753948);
      expect(parseMapInput('https://maps.apple.com/?ll=8.9950,38.7539&q=Dropped%20Pin')!.source, MapInputSource.apple);
      near(parseMapInput('https://www.openstreetmap.org/#map=17/8.99500/38.75390'), 8.995, 38.7539);
      near(parseMapInput('https://waze.com/ul?ll=8.995,38.7539&navigate=yes'), 8.995, 38.7539);
      expect(parseMapInput('https://maps.app.goo.gl/AbCdEf123'), isNull);
      expect(looksLikeMapLink('see https://maps.app.goo.gl/AbCdEf123'), isTrue);
    });
    test('plus codes', () {
      final z = decodePlusCode('8FVC9G8F+6X')!;
      expect([z.lat, z.lng].map((v) => v.toStringAsFixed(7)), ['47.3655625', '8.5249375']);
      final code10 = encodePlusPrefix(9.0192, 38.7525, 10);
      final full = '${code10.substring(0, 8)}+${code10.substring(8)}';
      final p = decodePlusCode(full)!;
      near(parseMapInput('${full.substring(4)} Addis Ababa'), p.lat, p.lng);
    });
  });

  group('map search box', () {
    Widget picker(FakeGeo g) => ProviderScope(overrides: [geoRepositoryProvider.overrideWithValue(g)], child: MaterialApp(theme: buildTheme(), home: const LocationPickerScreen(title: 'Pickup')));
    testWidgets('pasting Telegram coordinates moves the pin at once (no server)', (t) async {
      phone(t);
      final g = FakeGeo();
      await t.pumpWidget(picker(g));
      await t.enterText(find.byKey(const Key('map-search')), 'https://maps.google.com/maps?q=8.995082,38.753948');
      await t.pump();
      expect(find.text('From a Google Maps / Telegram link'), findsOneWidget);
      expect(find.textContaining('8.995082, 38.753948'), findsOneWidget);
      expect(g.resolved, isEmpty);
    });
    testWidgets('a short Google link is followed by the server', (t) async {
      phone(t);
      final g = FakeGeo();
      await t.pumpWidget(picker(g));
      await t.enterText(find.byKey(const Key('map-search')), 'https://maps.app.goo.gl/AbCdEf123');
      await t.pump(const Duration(milliseconds: 700));
      await t.pump();
      expect(g.resolved, ['https://maps.app.goo.gl/AbCdEf123']);
      expect(find.textContaining('8.995520, 38.789470'), findsOneWidget);
    });
    testWidgets('place search that is not set up says so (it used to fail silently)', (t) async {
      phone(t);
      final g = FakeGeo()..searchDisabled = true;
      await t.pumpWidget(picker(g));
      await t.enterText(find.byKey(const Key('map-search')), 'Edna Mall');
      await t.pump(const Duration(milliseconds: 700));
      await t.pump();
      expect(find.textContaining('Place search is not set up'), findsOneWidget);
    });
  });

  group('reports breakdown (added under the existing cards)', () {
    test('JSON → categories with fixed colour slots', () {
      final b = Breakdown.fromJson(breakdownJson());
      expect(b.categories.map((c) => '${c.code}:${c.slot}'), ['CREW:0', 'FUEL:1', 'SALARIES:4', 'RENT_OFFICE:5']);
      expect(slotColor(b.categories[2].slot), chartPalette[4]); // colour follows the category, not its rank
      expect(b.categories.first.subs.last.series.map((m) => m.toApi()), ['0.00', '0.00', '500.00']);
    });
    testWidgets('pie, category › subcategory list with dated entries, and the trend lines', (t) async {
      phone(t);
      final b = FakeBreakdown();
      await t.pumpWidget(reportsHost(FakeReports(), b));
      await t.pumpAndSettle();
      expect(find.text('Expenses by category'), findsOneWidget); // the existing card is still there
      final scroll = find.byType(Scrollable).first;
      await t.scrollUntilVisible(find.byKey(const Key('pie-card')), 300, scrollable: scroll);
      expect(find.text('Share by category'), findsOneWidget);
      await t.scrollUntilVisible(find.byKey(const Key('sub-CREW-LABOR')), 300, scrollable: scroll);
      expect(find.text('Category breakdown'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('sub-CREW-LABOR')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('sub-CREW-LABOR')));
      await t.pumpAndSettle();
      expect(b.asked, [('CREW', 'LABOR')]);
      expect(find.text('Abebe'), findsOneWidget);
      expect(find.textContaining('3/11/2026 · EXP-000012'), findsOneWidget);
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(const Key('trend-FUEL')), 300, scrollable: scroll);
      await t.ensureVisible(find.byKey(const Key('trend-FUEL')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('trend-FUEL')));
      await t.pumpAndSettle();
      expect(find.text('Fuel (job)'), findsWidgets);
      expect(find.byKey(const Key('trend-period')), findsOneWidget);
    });
    testWidgets('the calendar picks a day (Ethiopian by default) and the report follows', (t) async {
      phone(t);
      final r = FakeReports();
      await t.pumpWidget(ProviderScope(
        overrides: [periodReportRepositoryProvider.overrideWithValue(r), breakdownRepositoryProvider.overrideWithValue(FakeBreakdown())],
        child: MaterialApp(theme: buildTheme(), home: ReportsScreen(today: today, calendar: ReportCalendar.ethiopian)),
      ));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('pick-day')));
      await t.pumpAndSettle();
      expect(find.text('Hidar 2019'), findsOneWidget);
      await t.tap(find.byKey(const Key('dp-2026-11-21'))); // Hidar 12
      await t.tap(find.byKey(const Key('dp-ok')));
      await t.pumpAndSettle();
      expect(ymd(r.calls.last.anchor), '2026-11-21');
    });
    testWidgets('360 dp, text 1.6× — no overflow', (t) async {
      t.view.physicalSize = const Size(720, 1520);
      t.view.devicePixelRatio = 2.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(reportsHost(FakeReports(), FakeBreakdown(), mq: const MediaQueryData(size: Size(360, 760), textScaler: TextScaler.linear(1.6))));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(const Key('trend-card')), 400, scrollable: find.byType(Scrollable).first);
      expect(t.takeException(), isNull);
    });
  });

  group('share live location (like Telegram)', () {
    testWidgets('choose how long → link → Telegram / stop', (t) async {
      phone(t);
      final repo = FakeShares();
      final opened = <Uri>[];
      await t.pumpWidget(ProviderScope(
        overrides: [liveShareRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(theme: buildTheme(), home: Scaffold(body: ShareLiveSheet(jobId: 'j1', title: 'JOB-000003', launch: (u) async { opened.add(u); return true; }))),
      ));
      expect(t.widget<ChoiceChip>(find.byKey(const Key('len-untilJobEnds'))).selected, isTrue); // a job share ends with the job
      await t.tap(find.byKey(const Key('create-share')));
      await t.pumpAndSettle();
      expect(repo.created.single, (null, 'j1', ShareLength.untilJobEnds));
      expect(find.byKey(const Key('share-url')), findsOneWidget);
      await t.tap(find.byKey(const Key('share-telegram')));
      await t.pumpAndSettle();
      expect(opened.single.host, 't.me');
      expect(opened.single.queryParameters['url'], 'https://ops.example.et/t/${'a' * 43}');
      await t.tap(find.byKey(const Key('share-stop')));
      await t.pumpAndSettle();
      expect(repo.stopped, ['s1']);
    });
    test('a truck share without a job offers no "until the job ends"', () {
      expect(ShareLength.untilJobEnds.minutes(), isNull);
      expect(smsUri('https://x/t/1', 'Follow:').toString(), startsWith('sms:?body='));
    });
  });

  group('animated truck marker', () {
    test('compass bearing, glide and jitter', () {
      const a = LatLng(9.0, 38.75);
      expect(bearingDegrees(a, const LatLng(9.01, 38.75)), closeTo(0, 0.5)); // north
      expect(bearingDegrees(a, const LatLng(9.0, 38.76)), closeTo(90, 0.5)); // east
      expect(bearingDegrees(a, const LatLng(8.99, 38.75)), closeTo(180, 0.5));
      final m = TruckMotion(a);
      final t0 = DateTime(2026, 11, 23, 10);
      m.moveTo(const LatLng(9.0, 38.7501), t0); // ~11 m east
      expect(m.heading, closeTo(90, 1));
      expect(m.positionAt(t0).longitude, closeTo(38.75, 1e-9)); // starts where it was drawn
      expect(m.positionAt(t0.add(const Duration(milliseconds: 500))).longitude, greaterThan(38.75)); // gliding
      expect(m.positionAt(t0.add(const Duration(seconds: 2))).longitude, closeTo(38.7501, 1e-9)); // arrived
      m.moveTo(const LatLng(9.00001, 38.7501), t0.add(const Duration(seconds: 3))); // ~1 m: GPS jitter
      expect(m.heading, closeTo(90, 1)); // direction kept
    });
    Widget marker({required bool live, bool still = false}) => MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: still),
            child: Center(child: TruckMarker(color: Colors.green, live: live, pulse: 0.5, heading: 270)),
          ),
        );
    testWidgets('pulses only while live, never with reduced motion; faces west upright', (t) async {
      await t.pumpWidget(marker(live: true));
      expect(find.byKey(const Key('truck-pulse')), findsOneWidget);
      expect(t.widget<Transform>(find.byKey(const Key('truck-rotation'))).transform.getRotation().entry(0, 0), closeTo(1, 1e-6)); // 270° → upright, mirrored
      await t.pumpWidget(marker(live: false));
      expect(find.byKey(const Key('truck-pulse')), findsNothing);
      await t.pumpWidget(marker(live: true, still: true));
      expect(find.byKey(const Key('truck-pulse')), findsNothing);
    });
  });

  test('day cards say when the system closed them', () {
    final a = DayAppointment.fromJson({
      'id': 'a', 'number': 'APT-000007', 'status': 'CANCELLED', 'customer': 'shhhjj', 'schedule': {'utc': '2026-11-21T06:00:00Z'}, 'estimatedPrice': '15000.00',
      'trucks': [], 'needsTruck': false, 'actions': {'confirm': false, 'assignTruck': false, 'openJob': false}, 'autoClosed': 'AUTO_CANCELLED_NOT_STARTED',
    });
    expect(a.autoClosed, 'AUTO_CANCELLED_NOT_STARTED');
  });
}
