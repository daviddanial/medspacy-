// Fix 14 — drivers accept bookings on their day; the office opens a booking to edit or delete it.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/api/api_exception.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/money/money.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/appointments/domain/appointment_edit.dart';
import 'package:moving_ops/features/appointments/domain/booking.dart';
import 'package:moving_ops/features/appointments/presentation/edit_booking_screen.dart';
import 'package:moving_ops/features/booking_calendar/domain/availability.dart';
import 'package:moving_ops/features/booking_calendar/presentation/appointment_day_card.dart';
import 'package:moving_ops/features/booking_calendar/presentation/fleet_calendar_screen.dart';
import 'package:moving_ops/features/locations/domain/picked_location.dart';

/// Hidar 29, 2019 = 2026-12-08 — the owner's example: APT-000019 Beti, Isuzu NPR 2, morning.
final hidar29 = DateTime.utc(2026, 12, 8);

Map<String, dynamic> cardJson(String number, {String status = 'CONFIRMED', String? driver, String? offer = 'ON_ITS_DAY', bool edit = true}) => {
      'id': 'id-$number', 'number': number, 'status': status, 'customer': 'Beti', 'phone': '+251922222222',
      'schedule': {'utc': '2026-12-08T04:00:00.000Z', 'gregorian': '2026-12-08', 'localTime': '07:00'},
      'pickup': 'KAS Tower', 'destination': 'Bambis', 'estimatedPrice': '45000.00', 'job': null,
      'trucks': [{'vehicleId': 'v2', 'registrationNumber': 'AA-3-12346', 'name': 'Isuzu NPR 2', 'part': 'MORNING'}],
      'needsTruck': false, 'suggestedParts': ['MORNING'], 'continuesFromEarlierDay': false,
      'actions': {'confirm': status == 'PENDING', 'assignTruck': false, 'openJob': false, 'edit': edit, 'delete': edit},
      'driver': driver, 'waitingForDriver': offer == 'TODAY', 'driverOffer': offer,
    };

class FakeAvail implements AvailabilityRepository {
  bool deleted = false;
  @override
  Future<Map<DateTime, DayHeat>> month(MonthKey m) async => {
        for (final d in m.days()) d: DayHeat(date: d, level: DayLevel.free, ratio: 0, capacityMorning: 2, capacityAfternoon: 2, freeMorning: 2, freeAfternoon: 2),
      };
  @override
  Future<DayBoard> day(DateTime date) async => DayBoard.fromJson({
        'date': '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
        'vehicles': [
          {'vehicleId': 'v1', 'registrationNumber': 'AA-3-12345', 'name': 'Isuzu FSR 1', 'slots': {'MORNING': {'state': 'BOOKED', 'appointmentId': 'other', 'number': 'APT-000020', 'customer': 'Biruk', 'status': 'CONFIRMED'}, 'AFTERNOON': {'state': 'FREE'}}},
          {'vehicleId': 'v2', 'registrationNumber': 'AA-3-12346', 'name': 'Isuzu NPR 2', 'slots': {
            'MORNING': date == hidar29 && !deleted ? {'state': 'BOOKED', 'appointmentId': 'id-APT-000019', 'number': 'APT-000019', 'customer': 'Beti', 'status': 'CONFIRMED'} : {'state': 'FREE'},
            'AFTERNOON': {'state': 'FREE'}}},
        ],
        'appointments': date == hidar29 && !deleted ? [cardJson('APT-000019')] : <Map<String, dynamic>>[],
      });
  @override
  Future<void> confirmAppointment(String appointmentId) async {}
  @override
  Future<void> assignTruck(String appointmentId, String vehicleId) async {}
}

AppointmentDetails details({String? driver, String? jobNumber, bool canEdit = true}) => AppointmentDetails(
      id: 'id-APT-000019', number: 'APT-000019', status: jobNumber == null ? 'CONFIRMED' : 'CONVERTED_TO_JOB', start: DateTime.utc(2026, 12, 8, 4),
      customerName: 'Beti', customerPhone: '+251922222222', price: Money.parse('45000.00'),
      pickup: const PickedLocation(addressText: 'KAS Tower', lat: 8.9957, lng: 38.7896, source: PinSource.mapPin),
      destination: const PickedLocation(addressText: 'Bambis', lat: 9.0216, lng: 38.7623, source: PinSource.mapPin),
      date: hidar29, vehicleId: 'v2', slot: SlotChoice.morning, driver: driver, jobNumber: jobNumber,
      canEdit: canEdit, canDelete: canEdit, lockedReason: canEdit ? null : 'JOB-000021 has started — it can no longer be changed here',
    );

class FakeEdit implements AppointmentEditRepository {
  FakeEdit(this.current, {this.avail});
  AppointmentDetails current;
  final FakeAvail? avail;
  final patches = <Map<String, dynamic>>[];
  final deletes = <(String, String)>[];
  AppFailure? failWith;
  @override
  Future<AppointmentDetails> details(String id) async => current;
  @override
  Future<EditResult> update(String id, AppointmentPatch p) async {
    if (failWith != null) throw failWith!;
    patches.add(p.toApi());
    return (number: current.number, driverReleased: p.moves && p.date != current.date && current.driver != null, jobNumber: current.jobNumber);
  }
  @override
  Future<void> delete(String id, String reason) async {
    deletes.add((id, reason));
    avail?.deleted = true;
  }
}

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 4200);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
}

Widget editHost(FakeEdit repo, {FakeAvail? avail}) => ProviderScope(
      overrides: [appointmentEditRepositoryProvider.overrideWithValue(repo), availabilityRepositoryProvider.overrideWithValue(avail ?? FakeAvail())],
      child: MaterialApp(theme: buildTheme(), home: Builder(builder: (c) => Scaffold(body: Center(child: FilledButton(
        onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => EditBookingScreen(appointmentId: 'id-APT-000019', today: hidar29))),
        child: const Text('open'),
      ))))),
    );

Future<void> open(WidgetTester t, FakeEdit repo, {FakeAvail? avail}) async {
  await t.pumpWidget(editHost(repo, avail: avail));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

void main() {
  group('the change is sent as only what changed', () {
    test('nothing changed → empty; phone typed the local way is the same phone', () {
      final a = details();
      final p = AppointmentPatch.diff(a, date: hidar29, slot: SlotChoice.morning, days: 1, vehicleId: 'v2', price: Money.parse('45000'),
          customerName: ' Beti ', customerPhone: '0922 22 22 22', pickup: a.pickup, destination: a.destination, notes: '');
      expect(p.isEmpty, isTrue);
      expect(p.toApi(), isEmpty);
    });
    test('another day + price + name → slot, price, name (with "confirmed")', () {
      final a = details();
      final p = AppointmentPatch.diff(a, date: DateTime.utc(2026, 12, 10), slot: SlotChoice.afternoon, days: 1, vehicleId: 'v1', price: Money.parse('52000'),
          customerName: 'Beti Alemu', customerPhone: '+251922222222', pickup: a.pickup, destination: a.destination, notes: '', confirmed: true);
      expect(p.toApi(), {
        'slot': {'vehicleId': 'v1', 'date': '2026-12-10', 'parts': ['AFTERNOON'], 'days': 1},
        'estimatedPrice': '52000.00', 'customerName': 'Beti Alemu', 'confirmed': true,
      });
    });
  });

  group('office: tap the booking → Edit / Delete', () {
    testWidgets('the card has Edit; tapping it opens a menu with Edit booking and Delete booking', (t) async {
      tall(t);
      final avail = FakeAvail();
      final edit = FakeEdit(details(), avail: avail);
      await t.pumpWidget(ProviderScope(
        overrides: [availabilityRepositoryProvider.overrideWithValue(avail), appointmentEditRepositoryProvider.overrideWithValue(edit)],
        child: MaterialApp(theme: buildTheme(), home: FleetCalendarScreen(today: hidar29)),
      ));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('edit-APT-000019')), findsOneWidget);
      expect(find.text('Goes to all drivers on its day'), findsOneWidget);
      // tap the card
      await t.tap(find.text('APT-000019 · Beti'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('action-edit')), findsOneWidget);
      expect(find.byKey(const Key('action-delete')), findsOneWidget);
      // Delete → asks for a reason first
      await t.tap(find.byKey(const Key('action-delete')));
      await t.pumpAndSettle();
      expect(find.text('Delete APT-000019?'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const Key('delete-ok'))).onPressed, isNull);
      await t.enterText(find.byKey(const Key('delete-reason')), 'the customer cancelled');
      await t.pump();
      await t.tap(find.byKey(const Key('delete-ok')));
      await t.pumpAndSettle();
      expect(edit.deletes, [('id-APT-000019', 'the customer cancelled')]);
      expect(find.text('APT-000019 deleted'), findsOneWidget);
      expect(find.text('APT-000019 · Beti'), findsNothing); // gone from the day
    });

    testWidgets('tapping the booked slot on the truck board opens the same menu', (t) async {
      tall(t);
      await t.pumpWidget(ProviderScope(
        overrides: [availabilityRepositoryProvider.overrideWithValue(FakeAvail()), appointmentEditRepositoryProvider.overrideWithValue(FakeEdit(details()))],
        child: MaterialApp(theme: buildTheme(), home: FleetCalendarScreen(today: hidar29)),
      ));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('slot-v2-morning')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('action-edit')), findsOneWidget);
    });

    testWidgets('card: what the drivers see — not confirmed / today / taken', (t) async {
      DayAppointment a(Map<String, dynamic> j) => DayAppointment.fromJson(j);
      await t.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: ListView(children: [
        AppointmentDayCard(appointment: a(cardJson('APT-1', status: 'PENDING', offer: 'NEEDS_CONFIRM'))),
        AppointmentDayCard(appointment: a(cardJson('APT-2', offer: 'TODAY'))),
        AppointmentDayCard(appointment: a(cardJson('APT-3', driver: 'Abel Girma', offer: 'TAKEN'))),
      ]))));
      expect(find.text('Drivers get it on its day, after you confirm it'), findsOneWidget);
      expect(find.text('Sent to all drivers — waiting for one to accept'), findsOneWidget);
      expect(find.text('Driver: Abel Girma'), findsOneWidget);
    });
  });

  group('Edit booking screen', () {
    testWidgets('shows the booking as it is; change price and name → Save sends only those', (t) async {
      tall(t);
      final repo = FakeEdit(details());
      await open(t, repo);
      expect(find.text('Edit APT-000019'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Beti'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, '45000'), findsOneWidget);
      expect(find.textContaining('KAS Tower'), findsOneWidget);
      expect(find.byKey(const Key('edit-confirmed')), findsNothing); // not moved
      await t.enterText(find.byKey(const Key('edit-price')), '52000');
      await t.enterText(find.byKey(const Key('edit-name')), 'Beti Alemu');
      await t.tap(find.byKey(const Key('save-booking')));
      await t.pumpAndSettle();
      expect(repo.patches, [{'estimatedPrice': '52000.00', 'customerName': 'Beti Alemu'}]);
      expect(find.text('APT-000019 saved'), findsOneWidget);
      expect(find.text('Edit APT-000019'), findsNothing); // back to the calendar
    });

    testWidgets('another day: the driver warning, "customer agreed" switch, truck and date sent', (t) async {
      tall(t);
      final repo = FakeEdit(details(driver: 'Abel Girma', jobNumber: 'JOB-000021'));
      await open(t, repo);
      expect(find.text('JOB-000021 · Driver: Abel Girma'), findsOneWidget);
      await t.tap(find.byKey(const Key('edit-date')));
      await t.pumpAndSettle();
      await t.tap(find.text('10'));
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('edit-date-text')), findsOneWidget);
      expect(find.textContaining('Thu 10 Dec 2026'), findsOneWidget);
      expect(find.byKey(const Key('edit-confirmed')), findsOneWidget);
      expect(find.text('Abel Girma will no longer have it. Drivers get it again on the new day.'), findsOneWidget);
      await t.tap(find.byKey(const Key('save-booking')));
      await t.pumpAndSettle();
      expect(repo.patches.single['slot'], {'vehicleId': 'v2', 'date': '2026-12-10', 'parts': ['MORNING'], 'days': 1});
      expect(repo.patches.single['confirmed'], isTrue);
      expect(find.textContaining('the driver no longer has it'), findsOneWidget);
    });

    testWidgets('a taken truck cannot be chosen; the booking\'s own slot counts as free', (t) async {
      tall(t);
      await open(t, FakeEdit(details()));
      expect(t.widget<ListTile>(find.byKey(const Key('edit-truck-v1'))).enabled, isFalse); // APT-000020 has it
      expect(t.widget<ListTile>(find.byKey(const Key('edit-truck-v2'))).enabled, isTrue); // its own
      await t.tap(find.byKey(const Key('edit-slot-afternoon')));
      await t.pumpAndSettle();
      expect(t.widget<ListTile>(find.byKey(const Key('edit-truck-v1'))).enabled, isTrue);
    });

    testWidgets('the server refuses → its sentence is shown, the screen stays', (t) async {
      tall(t);
      final repo = FakeEdit(details())..failWith = const ConflictFailure('HAS_PAYMENTS', 'Money was received for APT-000019 (RCP-000004).');
      await open(t, repo);
      await t.enterText(find.byKey(const Key('edit-price')), '50000');
      await t.tap(find.byKey(const Key('save-booking')));
      await t.pumpAndSettle();
      expect(find.textContaining('RCP-000004'), findsOneWidget);
      expect(find.text('Edit APT-000019'), findsOneWidget);
    });

    testWidgets('a started move cannot be edited — says why', (t) async {
      tall(t);
      await open(t, FakeEdit(details(canEdit: false)));
      expect(find.byKey(const Key('edit-locked')), findsOneWidget);
      expect(find.textContaining('has started'), findsOneWidget);
      expect(find.byKey(const Key('save-booking')), findsNothing);
      expect(find.byKey(const Key('delete-booking')), findsNothing);
    });

    test('server JSON → details', () {
      final d = AppointmentDetails.fromJson({
        'id': 'x', 'number': 'APT-000019', 'status': 'CONFIRMED', 'start': '2026-12-08T04:00:00.000Z', 'date': '2026-12-08',
        'customer': {'id': 'c', 'fullName': 'Beti', 'primaryPhone': '+251922222222'}, 'estimatedPrice': '45000.00', 'notes': null,
        'pickup': {'addressText': 'KAS Tower', 'latitude': 8.9957, 'longitude': 38.7896, 'pinSource': 'MAP_PIN'},
        'destination': {'addressText': 'Bambis', 'latitude': 9.0216, 'longitude': 38.7623, 'pinSource': 'SEARCH_RESULT'},
        'slot': {'vehicleId': 'v2', 'date': '2026-12-08', 'parts': ['MORNING', 'AFTERNOON'], 'days': 2},
        'job': null, 'driver': null, 'canEdit': true, 'canDelete': true, 'lockedReason': null,
      });
      expect([d.slot, d.days, d.vehicleId, d.date, d.destination.source], [SlotChoice.fullDay, 2, 'v2', hidar29, PinSource.searchResult]);
    });
  });
}
