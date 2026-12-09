import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/booking_calendar/domain/availability.dart';
import 'package:moving_ops/features/booking_calendar/presentation/fleet_calendar_screen.dart';

final today = DateTime.utc(2026, 11, 22); // Hidar 13, 2019 (Sunday)

DayHeat heat(DateTime d, {int cap = 2, int fm = 2, int fa = 2}) {
  final booked = (cap - fm) + (cap - fa);
  final level = cap == 0 ? DayLevel.noCapacity : booked == 0 ? DayLevel.free : (fm + fa == 0 ? DayLevel.full : DayLevel.partial);
  return DayHeat(date: d, level: level, ratio: cap == 0 ? 0 : booked / (2 * cap), capacityMorning: cap, capacityAfternoon: cap, freeMorning: fm, freeAfternoon: fa);
}

class FakeAvailability implements AvailabilityRepository {
  @override
  Future<void> confirmAppointment(String appointmentId) async {}
  @override
  Future<void> assignTruck(String appointmentId, String vehicleId) async {}
  final requested = <MonthKey>[];
  @override
  Future<Map<DateTime, DayHeat>> month(MonthKey m) async {
    requested.add(m);
    final out = <DateTime, DayHeat>{for (final d in m.days()) d: heat(d)};
    out[DateTime.utc(2026, 11, 23)] = heat(DateTime.utc(2026, 11, 23), fm: 1); // partial: morning 1 free
    out[DateTime.utc(2026, 11, 24)] = heat(DateTime.utc(2026, 11, 24), fm: 0, fa: 0); // full
    out[DateTime.utc(2026, 11, 25)] = heat(DateTime.utc(2026, 11, 25), cap: 0, fm: 0, fa: 0); // no truck
    return out;
  }

  @override
  Future<DayBoard> day(DateTime date) async => DayBoard(date: date, vehicles: [
        VehicleDay(vehicleId: 'v1', registration: '3-A12345', name: 'Isuzu FSR 1',
            morning: date == DateTime.utc(2026, 11, 23) ? const BookedSlot(appointmentId: 'a1', number: 'APT-000010', customer: 'Abebe Kebede', status: 'CONFIRMED') : const FreeSlot(),
            afternoon: const FreeSlot()),
        const VehicleDay(vehicleId: 'v2', registration: '3-B55555', name: 'Isuzu NPR 2', morning: FreeSlot(), afternoon: BlockedSlot('Engine service')),
      ]);
}

/// Phone-sized screen (≈ 400×880 dp) so the day panel is laid out under the grid.
void phone(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 2376);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
}

Widget host(FakeAvailability repo, {BookSlot? onBook}) => ProviderScope(
      overrides: [availabilityRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(theme: buildTheme(), home: FleetCalendarScreen(today: today, onBook: onBook)),
    );

void main() {
  group('month grid', () {
    test('Hidar 2019: 30 days, starts Tuesday 2026-11-10 (Monday-first grid)', () {
      final g = monthGrid(const MonthKey(CalendarMode.ethiopian, 2019, 3));
      expect(g.first.first, isNull);
      expect(g.first[1], DateTime.utc(2026, 11, 10));
      expect(g.expand((r) => r).whereType<DateTime>().length, 30);
      expect(g.every((r) => r.length == 7), isTrue);
    });
    test('Pagume 2019 has 6 days (leap), Pagume 2018 has 5; navigation wraps', () {
      expect(const MonthKey(CalendarMode.ethiopian, 2019, 13).days().length, 6);
      expect(const MonthKey(CalendarMode.ethiopian, 2018, 13).days().length, 5);
      expect(const MonthKey(CalendarMode.ethiopian, 2019, 13).next(), const MonthKey(CalendarMode.ethiopian, 2020, 1));
      expect(const MonthKey(CalendarMode.ethiopian, 2019, 12).next(), const MonthKey(CalendarMode.ethiopian, 2019, 13));
      expect(const MonthKey(CalendarMode.gregorian, 2026, 1).previous(), const MonthKey(CalendarMode.gregorian, 2025, 12));
    });
    test('today is in Hidar 2019 / November 2026', () {
      expect(MonthKey.containing(today, CalendarMode.ethiopian), const MonthKey(CalendarMode.ethiopian, 2019, 3));
      expect(MonthKey.containing(today, CalendarMode.gregorian), const MonthKey(CalendarMode.gregorian, 2026, 11));
    });
    test('API JSON maps to DayHeat', () {
      final h = DayHeat.fromJson({'date': '2026-11-24', 'level': 'PARTIAL', 'ratio': 0.5, 'capacity': {'MORNING': 2, 'AFTERNOON': 2}, 'free': {'MORNING': 0, 'AFTERNOON': 2}});
      expect(h.level, DayLevel.partial);
      expect(h.morningFull, isTrue);
      expect(h.afternoonFull, isFalse);
    });
  });

  group('one-screen booking calendar', () {
    testWidgets('shows the Ethiopian month with heat levels readable by screen readers', (t) async {
      phone(t);
      await t.pumpWidget(host(FakeAvailability()));
      await t.pumpAndSettle();
      expect(find.text('Hidar 2019'), findsOneWidget);
      expect(find.bySemanticsLabel('Hidar 15, 2019: fully booked, morning full, afternoon full'), findsOneWidget);
      expect(find.bySemanticsLabel('Hidar 14, 2019: 3 of 4 slots free'), findsOneWidget);
      expect(find.bySemanticsLabel('Hidar 16, 2019: no truck available'), findsOneWidget);
      expect(find.text('Free'), findsWidgets); // legend + free slots of today
    });

    testWidgets('selecting a day shows every truck × morning/afternoon on the same screen', (t) async {
      phone(t);
      await t.pumpWidget(host(FakeAvailability()));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('day-2026-11-23')));
      await t.pumpAndSettle();
      expect(find.text('Morning 1/2 free · Afternoon 2/2 free'), findsOneWidget);
      expect(find.text('Abebe Kebede'), findsOneWidget); // booked morning slot
      expect(find.text('Engine service'), findsOneWidget); // blocked afternoon
    });

    testWidgets('tapping a free slot starts a booking for that truck, date and half-day', (t) async {
      phone(t);
      final booked = <String>[];
      await t.pumpWidget(host(FakeAvailability(), onBook: (_, v, d, p) => booked.add('${v.vehicleId}|${d.toIso8601String().substring(0, 10)}|${p.toApi()}')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('slot-v2-morning')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('slot-v2-morning')));
      await t.tap(find.byKey(const Key('slot-v2-afternoon'))); // blocked: no action
      expect(booked, ['v2|2026-11-22|MORNING']);
    });

    testWidgets('no overflow on a narrow phone with large system text (1.6×)', (t) async {
      t.view.physicalSize = const Size(720, 1520); // 360×760 dp, small Android phone
      t.view.devicePixelRatio = 2.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(ProviderScope(
        overrides: [availabilityRepositoryProvider.overrideWithValue(FakeAvailability())],
        child: MaterialApp(theme: buildTheme(), home: MediaQuery(data: const MediaQueryData(size: Size(360, 760), textScaler: TextScaler.linear(1.6)), child: FleetCalendarScreen(today: today))),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull); // a RenderFlex overflow would be reported here
    });

    testWidgets('switch to Gregorian and move months; months are fetched once', (t) async {
      phone(t);
      final repo = FakeAvailability();
      await t.pumpWidget(host(repo));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('next-month')));
      await t.pumpAndSettle();
      expect(find.text('Tahsas 2019'), findsOneWidget);
      await t.tap(find.byKey(const Key('mode-toggle')));
      await t.pumpAndSettle();
      expect(find.text('November 2026'), findsOneWidget);
      expect(repo.requested.where((m) => m == const MonthKey(CalendarMode.ethiopian, 2019, 4)).length, 1); // prefetched once, reused
    });
  });
}
