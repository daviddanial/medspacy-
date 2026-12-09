// Fix 14 previews (real fonts, Bet palette).
//   flutter test test_preview/fix14_preview_test.dart --update-goldens
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/appointments/presentation/edit_booking_screen.dart';
import 'package:moving_ops/features/authentication/domain/session.dart';
import 'package:moving_ops/features/booking_calendar/presentation/fleet_calendar_screen.dart';
import 'package:moving_ops/features/driver_home/domain/driver_offer.dart';
import 'package:moving_ops/features/driver_home/presentation/driver_home_screen.dart';
import 'package:moving_ops/features/moving_jobs/domain/job_status.dart';
import 'package:moving_ops/l10n/app_localizations.dart';
import '../test/fix09_test.dart' show FakeJobs, NoTasks, driverPerms, job, session;
import '../test/fix13_test.dart' show FakeOffers, at;
import '../test/fix14_test.dart' show FakeAvail, FakeEdit, details, hidar29;

const bet = BrandPalette(primary: Color(0xFF26405A), accent: Color(0xFFEB5529), positive: Color(0xFF236A5B), negative: Color(0xFFD03A2A), paper: Color(0xFFF0E7DD));

Future<void> _font(String family, List<String> paths) async {
  final loader = FontLoader(family);
  for (final p in paths) {
    if (File(p).existsSync()) loader.addFont(Future.value(ByteData.sublistView(File(p).readAsBytesSync())));
  }
  await loader.load();
}

Widget _app(Widget home, List<Override> overrides) {
  final theme = buildTheme(bet);
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'NotoSans'), primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'NotoSans')),
      locale: const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('am')],
      localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: home,
    ),
  );
}

void main() {
  setUpAll(() async {
    await _font('NotoSans', ['assets/fonts/NotoSans-Regular.ttf', 'assets/fonts/NotoSans-Bold.ttf']);
    await _font('NotoSansEthiopic', ['assets/fonts/NotoSansEthiopic-Regular.ttf', 'assets/fonts/NotoSansEthiopic-Bold.ttf']);
    final root = Platform.environment['FLUTTER_ROOT'] ?? '';
    await _font('MaterialIcons', ['$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  void phone(WidgetTester t, {double h = 860}) {
    t.view.physicalSize = Size(400 * 2.6, h * 2.6);
    t.view.devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
  }

  testWidgets('office: tap the booking → Edit booking / Delete booking', (t) async {
    phone(t);
    final avail = FakeAvail();
    await t.pumpWidget(_app(FleetCalendarScreen(today: hidar29), [
      availabilityRepositoryProvider.overrideWithValue(avail),
      appointmentEditRepositoryProvider.overrideWithValue(FakeEdit(details(), avail: avail)),
    ]));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('edit-APT-000019')), 300, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('appt-menu-APT-000019')));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/fix14_office_menu.png'));
  });

  testWidgets('office: Edit booking — moved to another day', (t) async {
    phone(t, h: 1560);
    await t.pumpWidget(_app(Builder(builder: (c) => Scaffold(body: Center(child: FilledButton(
      onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => EditBookingScreen(appointmentId: 'id-APT-000019', today: hidar29))),
      child: const Text('open'),
    )))), [
      availabilityRepositoryProvider.overrideWithValue(FakeAvail()),
      appointmentEditRepositoryProvider.overrideWithValue(FakeEdit(details(driver: 'Abel Girma', jobNumber: 'JOB-000021'))),
    ]));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('edit-date')));
    await t.pumpAndSettle();
    await t.tap(find.text('10'));
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/fix14_edit_booking.png'));
  });

  testWidgets("driver: only today's confirmed bookings", (t) async {
    phone(t);
    await t.pumpWidget(_app(const DriverHomeScreen(), [
      jobRepositoryProvider.overrideWithValue(FakeJobs([job('JOB-000003', JobStatus.completed, day: 22)])),
      pendingSyncCountProvider.overrideWith((_) => Stream.value(0)),
      taskLogRepositoryProvider.overrideWithValue(NoTasks()),
      driverOfferRepositoryProvider.overrideWithValue(FakeOffers([
        DriverOffer(kind: 'APPOINTMENT', id: 'a', number: 'APT-000019', customer: 'Beti', start: at, end: at.add(const Duration(hours: 5)),
            pickup: 'KAS Tower, ኢትዮ ቻይና መንገድ', destination: 'ባምቢስ, ጀሞ ኬኒያታ ጎዳና', vehicle: 'AA-3-12346 · Isuzu NPR 2 · Morning', confirmed: true, mine: false),
      ])),
      sessionProvider.overrideWith((_) => session(AppRole.driver, driverPerms)),
    ]));
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/fix14_driver_today.png'));
  });
}
