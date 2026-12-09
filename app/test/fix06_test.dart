import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/booking_calendar/domain/availability.dart';
import 'package:moving_ops/features/booking_calendar/presentation/fleet_calendar_screen.dart';

/// Hidar 12, 2019 = 2026-11-21: the owner's example — APT-000007 PENDING with no truck.
final hidar12 = DateTime.utc(2026, 11, 21);
final today = DateTime.utc(2026, 11, 22);

Map<String, dynamic> card(String number, String status, {List<Map<String, dynamic>> trucks = const [], bool needsTruck = false, bool confirm = false, String time = '06:00:00.000Z', Map<String, dynamic>? job}) => {
      'id': 'id-$number', 'number': number, 'status': status, 'customer': number == 'APT-000007' ? 'shhhjj' : 'Flow Test Customer', 'phone': '+251911223344',
      'schedule': {'utc': '2026-11-21T$time', 'gregorian': '2026-11-21', 'localTime': '09:00'},
      'pickup': 'summit', 'destination': 'hshs', 'estimatedPrice': '15000.00', 'job': job, 'trucks': trucks,
      'needsTruck': needsTruck, 'suggestedParts': ['MORNING'], 'continuesFromEarlierDay': false,
      'actions': {'confirm': confirm, 'assignTruck': needsTruck, 'openJob': job != null},
    };

class FakeAvailability implements AvailabilityRepository {
  final confirmed = <String>[];
  final assigned = <(String, String)>[];

  @override
  Future<Map<DateTime, DayHeat>> month(MonthKey m) async => {
        for (final d in m.days())
          d: DayHeat(date: d, level: DayLevel.free, ratio: 0, capacityMorning: 2, capacityAfternoon: 2, freeMorning: 2, freeAfternoon: 2,
              appointments: d == hidar12 ? DayAppointmentCounts(total: 2, waiting: 1, needsTruck: assigned.isEmpty ? 1 : 0) : DayAppointmentCounts.none),
      };

  @override
  Future<DayBoard> day(DateTime date) async => DayBoard.fromJson({
        'date': '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
        'windows': {'MORNING': {'start': '07:00', 'end': '12:30'}, 'AFTERNOON': {'start': '13:00', 'end': '18:30'}},
        'vehicles': [
          {'vehicleId': 'v1', 'registrationNumber': 'AA-3-12345', 'name': 'Isuzu FSR 1', 'slots': {'MORNING': {'state': 'BOOKED', 'appointmentId': 'x', 'number': 'APT-000008', 'customer': 'Almaz', 'status': 'CONFIRMED', 'jobNumber': null}, 'AFTERNOON': {'state': 'FREE'}}},
          {'vehicleId': 'v2', 'registrationNumber': 'AA-3-12346', 'name': 'Isuzu NPR 2', 'slots': {'MORNING': {'state': 'FREE'}, 'AFTERNOON': {'state': 'FREE'}}},
        ],
        'appointments': date == hidar12
            ? [
                card('APT-000007', 'PENDING', needsTruck: assigned.isEmpty, confirm: true, trucks: assigned.isEmpty ? [] : [{'vehicleId': 'v2', 'registrationNumber': 'AA-3-12346', 'name': 'Isuzu NPR 2', 'part': 'MORNING'}]),
                card('APT-000002', 'CANCELLED'),
              ]
            : <Map<String, dynamic>>[],
      });

  @override
  Future<void> confirmAppointment(String appointmentId) async => confirmed.add(appointmentId);
  @override
  Future<void> assignTruck(String appointmentId, String vehicleId) async => assigned.add((appointmentId, vehicleId));
}

Widget host(FakeAvailability repo, {MediaQueryData? mq}) {
  Widget screen = FleetCalendarScreen(today: today);
  if (mq != null) screen = MediaQuery(data: mq, child: screen);
  return ProviderScope(overrides: [availabilityRepositoryProvider.overrideWithValue(repo)], child: MaterialApp(theme: buildTheme(), home: screen));
}

Finder get listScroll => find.byType(Scrollable).first;

void main() {
  test('server JSON → cards and counts; an older server without the fields still parses', () {
    final b = DayBoard.fromJson({'date': '2026-11-21', 'vehicles': [], 'appointments': [card('APT-000007', 'PENDING', needsTruck: true, confirm: true)]});
    final a = b.appointments.single;
    expect([a.number, a.needsTruck, a.canConfirm, a.canAssignTruck], ['APT-000007', true, true, true]);
    expect(a.suggestedParts, {SlotPart.morning});
    expect(a.price.toApi(), '15000.00');
    expect(DayBoard.fromJson({'date': '2026-11-21', 'vehicles': []}).appointments, isEmpty);
    final h = DayHeat.fromJson({'date': '2026-11-21', 'level': 'FREE', 'ratio': 0, 'capacity': {'MORNING': 1, 'AFTERNOON': 1}, 'free': {'MORNING': 1, 'AFTERNOON': 1}});
    expect(h.appointments.total, 0);
  });

  testWidgets('tap Hidar 12 → trucks, then scroll → its appointment cards; slot-less one is visible and can get a truck', (t) async {
    t.view.physicalSize = const Size(1080, 2376);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    final repo = FakeAvailability();
    await t.pumpWidget(host(repo));
    await t.pumpAndSettle();
    // the day cell carries a badge (orange: not on a truck)
    expect(find.descendant(of: find.byKey(const Key('day-2026-11-21')), matching: find.byKey(const Key('appt-badge'))), findsOneWidget);
    await t.tap(find.byKey(const Key('day-2026-11-21')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('slot-v2-morning')), findsOneWidget); // the truck board is unchanged
    await t.scrollUntilVisible(find.byKey(const Key('appt-card-APT-000007')), 300, scrollable: listScroll);
    expect(find.text('Appointments on this day (2)'), findsOneWidget);
    expect(find.text('APT-000007 · shhhjj'), findsOneWidget);
    expect(find.byKey(const Key('needs-truck')), findsOneWidget);
    expect(find.text('Closed'), findsOneWidget); // the cancelled one, last

    // Assign truck: only trucks free for the morning are offered (v1 is booked in the morning)
    await t.ensureVisible(find.byKey(const Key('assign-APT-000007'))); // clear of the floating New booking button
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('assign-APT-000007')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('pick-v1')), findsNothing);
    await t.tap(find.byKey(const Key('pick-v2')));
    await t.pumpAndSettle();
    expect(repo.assigned, [('id-APT-000007', 'v2')]);
    expect(find.text('Truck assigned to APT-000007'), findsOneWidget);
    await t.scrollUntilVisible(find.textContaining('AA-3-12346 · Isuzu NPR 2 · Morning'), 200, scrollable: listScroll);
    expect(find.byKey(const Key('needs-truck')), findsNothing);

    await t.scrollUntilVisible(find.byKey(const Key('confirm-APT-000007')), 200, scrollable: listScroll);
    await t.ensureVisible(find.byKey(const Key('confirm-APT-000007'))); // clear of the floating New booking button
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirm-APT-000007')));
    await t.pumpAndSettle();
    expect(repo.confirmed, ['id-APT-000007']);
  });

  testWidgets('a day without appointments says so', (t) async {
    t.view.physicalSize = const Size(1080, 2376);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(host(FakeAvailability()));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('day-appointments-title')), 300, scrollable: listScroll);
    expect(find.text('No appointments on this day'), findsOneWidget);
  });

  testWidgets('360 dp, text 1.6× — cards and badges do not overflow', (t) async {
    t.view.physicalSize = const Size(720, 1520);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(host(FakeAvailability(), mq: const MediaQueryData(size: Size(360, 760), textScaler: TextScaler.linear(1.6))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('day-2026-11-21')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('appt-card-APT-000002')), 300, scrollable: listScroll);
    expect(t.takeException(), isNull);
  });
}
