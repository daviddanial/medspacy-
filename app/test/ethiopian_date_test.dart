import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/calendar/ethiopian_date.dart';

// SAME vectors as backend/tests/unit/ethiopian-calendar.test.ts
const vectors = <(String, int, int, int)>[
  ('2023-09-11', 2015, 13, 6),
  ('2023-09-12', 2016, 1, 1),
  ('2024-01-07', 2016, 4, 28),
  ('2024-02-29', 2016, 6, 21),
  ('2024-09-10', 2016, 13, 5),
  ('2024-09-11', 2017, 1, 1),
  ('2025-09-11', 2018, 1, 1),
  ('2019-09-12', 2012, 1, 1),
  ('2000-01-01', 1992, 4, 22),
];

void main() {
  for (final (g, y, m, d) in vectors) {
    test('$g <-> $y-$m-$d', () {
      final greg = DateTime.parse(g);
      expect(EthiopianDate.fromGregorian(greg), EthiopianDate(y, m, d));
      expect(EthiopianDate(y, m, d).toGregorian(), DateTime.utc(greg.year, greg.month, greg.day));
    });
  }

  test('round trip 1990-2040', () {
    for (var t = DateTime.utc(1990); t.isBefore(DateTime.utc(2040)); t = t.add(const Duration(days: 1))) {
      expect(EthiopianDate.fromGregorian(t).toGregorian(), t);
    }
  });

  test('Pagume 6 only in leap years', () {
    expect(const EthiopianDate(2015, 13, 6).isValid, isTrue);
    expect(const EthiopianDate(2016, 13, 6).isValid, isFalse);
    expect(() => const EthiopianDate(2016, 13, 6).toGregorian(), throwsArgumentError);
  });

  test('instant crosses UTC midnight correctly (Addis UTC+3)', () {
    final i = const EthiopianDate(2017, 1, 1).toInstant(1, 30);
    expect(i, DateTime.utc(2024, 9, 10, 22, 30));
    expect(EthiopianDate.fromInstant(i), const EthiopianDate(2017, 1, 1));
  });

  test('Ethiopian clock', () {
    expect(ethiopianClock(7, 0).hour, 1);
    expect(ethiopianClock(8, 30).hour, 2);
    expect(ethiopianClock(0, 15).hour, 6);
  });
}
