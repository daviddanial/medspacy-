// Fix 13 — every booking is sent to all drivers; the first to accept takes it.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/api/api_exception.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/money/money.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/authentication/domain/session.dart';
import 'package:moving_ops/features/booking_calendar/domain/availability.dart';
import 'package:moving_ops/features/booking_calendar/presentation/appointment_day_card.dart';
import 'package:moving_ops/features/driver_home/domain/driver_offer.dart';
import 'package:moving_ops/features/driver_home/presentation/driver_home_screen.dart';
import 'package:moving_ops/features/moving_jobs/domain/job_status.dart';
import 'package:moving_ops/l10n/app_localizations.dart';

import 'slide_helper.dart';
import 'fix09_test.dart' show FakeAuth, FakeJobs, NoTasks, driverPerms, job, session;

final at = DateTime.utc(2026, 12, 8, 4); // Hidar 29, 2019 · 07:00 Addis
DriverOffer offer(String n, {bool confirmed = true, bool mine = false, String? clash, String customer = 'Beti'}) => DriverOffer(
      kind: 'APPOINTMENT', id: 'id-$n', number: n, customer: customer, start: at, end: at.add(const Duration(hours: 5)),
      pickup: 'KAS Tower, ኢትዮ ቻይና መንገድ', destination: 'ባምቢስ, ጀሞ ኬኒያታ ጎዳና', vehicle: 'AA-3-12346 · Isuzu NPR 2 · Morning',
      confirmed: confirmed, mine: mine, clash: clash,
    );

class FakeOffers implements DriverOfferRepository {
  FakeOffers(this.list);
  List<DriverOffer> list;
  final accepted = <String>[];
  final givenBack = <String>[];
  AppFailure? failWith;
  @override
  Future<List<DriverOffer>> offers() async => list;
  @override
  Future<AcceptResult> accept(DriverOffer o) async {
    if (failWith != null) throw failWith!;
    accepted.add(o.number);
    list = list.where((x) => x.id != o.id).toList();
    return (isJob: o.confirmed, jobNumber: o.confirmed ? 'JOB-000021' : null);
  }
  @override
  Future<void> giveBack({required String kind, required String id}) async => givenBack.add('$kind:$id');
}

void main() {
  late FakeOffers repo;
  Future<void> pump(WidgetTester t, List<DriverOffer> offers, {AppRole role = AppRole.driver}) async {
    t.view.physicalSize = const Size(1080, 5000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    repo = FakeOffers(offers);
    await t.pumpWidget(ProviderScope(
      overrides: [
        jobRepositoryProvider.overrideWithValue(FakeJobs([job('JOB-000003', JobStatus.completed, day: 22)])),
        authRepositoryProvider.overrideWithValue(FakeAuth()),
        pendingSyncCountProvider.overrideWith((_) => Stream.value(0)),
        taskLogRepositoryProvider.overrideWithValue(NoTasks()),
        driverOfferRepositoryProvider.overrideWithValue(repo),
        sessionProvider.overrideWith((_) => session(role, driverPerms)),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        locale: const Locale('en'),
        supportedLocales: const [Locale('en'), Locale('am')],
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: const DriverHomeScreen(),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('the booked moves (APT-000019, APT-000020) are on the driver\'s screen with Accept — no price', (t) async {
    await pump(t, [offer('APT-000019'), offer('APT-000020', customer: 'Biruk')]);
    expect(find.text("Today's bookings (2)"), findsOneWidget);
    expect(find.text('Confirmed moves for today, sent to all drivers. The first driver who accepts gets it. Other days come on their day.'), findsOneWidget);
    expect(find.byKey(const Key('accept-APT-000019')), findsOneWidget);
    expect(find.byKey(const Key('accept-APT-000020')), findsOneWidget);
    expect(find.textContaining('ETB'), findsNothing);
    expect(find.text('No jobs to do right now'), findsOneWidget); // his own jobs list is still there
  });

  // Fix 17: Accept is a slide (the slide is the confirmation — no dialog any more)
  testWidgets('slide to Accept → it is his: "… is in My jobs"; gone from the list', (t) async {
    await pump(t, [offer('APT-000019'), offer('APT-000020', customer: 'Biruk')]);
    await t.tap(find.byKey(const Key('accept-APT-000019'))); // a tap only nudges the knob
    await t.pumpAndSettle();
    expect(repo.accepted, isEmpty);
    await slideToConfirm(t, find.byKey(const Key('accept-APT-000019')));
    expect(repo.accepted, ['APT-000019']);
    expect(find.text('APT-000019 is yours — JOB-000021 is in My jobs'), findsOneWidget);
    expect(find.byKey(const Key('accept-APT-000019')), findsNothing);
    expect(find.text("Today's bookings (1)"), findsOneWidget);
  });

  testWidgets('another driver was faster → he is told, nothing breaks', (t) async {
    await pump(t, [offer('APT-000019')]);
    repo.failWith = const ConflictFailure('OFFER_TAKEN', 'Another driver already accepted APT-000019');
    await slideToConfirm(t, find.byKey(const Key('accept-APT-000019')));
    expect(find.text('Another driver already accepted APT-000019'), findsOneWidget);
  });

  testWidgets('same time as his own job → no Accept, says why; not confirmed yet → says so', (t) async {
    await pump(t, [offer('APT-000020', clash: 'JOB-000021'), offer('APT-000022', confirmed: false)]);
    expect(find.byKey(const Key('accept-APT-000020')), findsNothing);
    expect(find.text('You already have JOB-000021 at this time'), findsOneWidget);
    expect(find.byKey(const Key('not-confirmed-APT-000022')), findsOneWidget);
    expect(find.byKey(const Key('accept-APT-000022')), findsOneWidget);
  });

  testWidgets('accepted, waiting for the office → "You accepted it" + Give back', (t) async {
    await pump(t, [offer('APT-000022', confirmed: false, mine: true)]);
    expect(find.text('Accepted bookings'), findsOneWidget);
    expect(find.byKey(const Key('accepted-APT-000022')), findsOneWidget);
    await t.tap(find.byKey(const Key('give-back-APT-000022')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('give-back-ok')));
    await t.pumpAndSettle();
    expect(repo.givenBack, ['appointment:id-APT-000022']);
  });

  testWidgets('a job he has not started yet can be given back', (t) async {
    t.view.physicalSize = const Size(1080, 5000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    repo = FakeOffers([]);
    await t.pumpWidget(ProviderScope(
      overrides: [
        jobRepositoryProvider.overrideWithValue(FakeJobs([job('JOB-000021', JobStatus.assigned), job('JOB-000008', JobStatus.loading)])),
        authRepositoryProvider.overrideWithValue(FakeAuth()),
        pendingSyncCountProvider.overrideWith((_) => Stream.value(0)),
        taskLogRepositoryProvider.overrideWithValue(NoTasks()),
        driverOfferRepositoryProvider.overrideWithValue(repo),
        sessionProvider.overrideWith((_) => session(AppRole.driver, driverPerms)),
      ],
      child: MaterialApp(theme: buildTheme(), localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate], home: const DriverHomeScreen()),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('give-back-JOB-000021')), findsOneWidget);
    expect(find.byKey(const Key('give-back-JOB-000008')), findsNothing); // started → finish it instead
    await t.tap(find.byKey(const Key('give-back-JOB-000021')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('give-back-ok')));
    await t.pumpAndSettle();
    expect(repo.givenBack, ['job:id-JOB-000021']);
  });

  testWidgets('only drivers get bookings (a packer\'s screen has no list)', (t) async {
    await pump(t, [offer('APT-000019')], role: AppRole.packer);
    expect(find.byKey(const Key('offers-header')), findsNothing);
  });

  testWidgets('office calendar card: who took it, or "sent to all drivers — waiting"', (t) async {
    DayAppointment a(String n, {String? driver, bool waiting = false}) => DayAppointment(
          id: n, number: n, status: 'CONFIRMED', customer: 'Beti', phone: '', start: at, pickup: 'KAS Tower', destination: 'Bambis',
          price: Money.parse('60000'), trucks: const [], needsTruck: false, suggestedParts: const {}, canConfirm: false, canAssignTruck: false,
          driver: driver, waitingForDriver: waiting,
        );
    await t.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: ListView(children: [
      AppointmentDayCard(appointment: a('APT-000019', driver: 'Abel Girma')),
      AppointmentDayCard(appointment: a('APT-000020', waiting: true)),
    ]))));
    expect(find.text('Driver: Abel Girma'), findsOneWidget);
    expect(find.text('Sent to all drivers — waiting for one to accept'), findsOneWidget);
  });
}
