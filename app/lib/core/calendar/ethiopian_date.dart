/// Ethiopian <-> Gregorian conversion. Logic-identical to backend/src/lib/ethiopian-calendar.ts and
/// covered by the SAME test vectors. The app never stores an Ethiopian date: it derives it from the
/// canonical UTC instant returned by the API, evaluated in Africa/Addis_Ababa (UTC+3, no DST).
library;

const int _epoch = 1723856;
const Duration addisOffset = Duration(hours: 3);

int _fdiv(int a, int b) => (a / b).floor();
int _mod(int a, int b) => a - b * _fdiv(a, b);

const ethiopianMonthsAm = ['መስከረም', 'ጥቅምት', 'ኅዳር', 'ታኅሣሥ', 'ጥር', 'የካቲት', 'መጋቢት', 'ሚያዝያ', 'ግንቦት', 'ሰኔ', 'ሐምሌ', 'ነሐሴ', 'ጳጉሜ'];
const ethiopianMonthsEn = ['Meskerem', 'Tikimt', 'Hidar', 'Tahsas', 'Tir', 'Yekatit', 'Megabit', 'Miyazya', 'Ginbot', 'Sene', 'Hamle', 'Nehase', 'Pagume'];

class EthiopianDate {
  const EthiopianDate(this.year, this.month, this.day);

  final int year;
  final int month; // 1..13
  final int day;

  static bool isLeapYear(int year) => _mod(year, 4) == 3;

  static int daysInMonth(int year, int month) {
    if (month < 1 || month > 13) throw RangeError.range(month, 1, 13, 'month');
    if (month <= 12) return 30;
    return isLeapYear(year) ? 6 : 5;
  }

  bool get isValid => year >= 1 && month >= 1 && month <= 13 && day >= 1 && day <= daysInMonth(year, month);

  int toJdn() => _epoch + 365 + 365 * (year - 1) + _fdiv(year, 4) + 30 * month + day - 31;

  factory EthiopianDate.fromJdn(int jdn) {
    final r = _mod(jdn - _epoch, 1461);
    final n = _mod(r, 365) + 365 * _fdiv(r, 1460);
    final year = 4 * _fdiv(jdn - _epoch, 1461) + _fdiv(r, 365) - _fdiv(r, 1460);
    return EthiopianDate(year, _fdiv(n, 30) + 1, _mod(n, 30) + 1);
  }

  /// [g] is interpreted as a calendar date (time ignored).
  factory EthiopianDate.fromGregorian(DateTime g) => EthiopianDate.fromJdn(gregorianToJdn(g.year, g.month, g.day));

  /// Ethiopian calendar date of a canonical instant, as seen in Addis Ababa.
  factory EthiopianDate.fromInstant(DateTime instant) => EthiopianDate.fromGregorian(addisLocal(instant));

  /// Gregorian calendar date (UTC midnight used purely as a date holder).
  DateTime toGregorian() {
    if (!isValid) throw ArgumentError('Invalid Ethiopian date $year-$month-$day');
    return jdnToGregorian(toJdn());
  }

  /// Canonical UTC instant for this Ethiopian date at an Addis Ababa wall-clock time.
  DateTime toInstant(int hour, int minute) {
    final g = toGregorian();
    return DateTime.utc(g.year, g.month, g.day, hour, minute).subtract(addisOffset);
  }

  String format({String locale = 'am'}) =>
      '${(locale == 'am' ? ethiopianMonthsAm : ethiopianMonthsEn)[month - 1]} $day, $year';

  @override
  bool operator ==(Object other) => other is EthiopianDate && other.year == year && other.month == month && other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() => 'EthiopianDate($year-$month-$day)';
}

int gregorianToJdn(int year, int month, int day) {
  final a = _fdiv(14 - month, 12);
  final y = year + 4800 - a;
  final m = month + 12 * a - 3;
  return day + _fdiv(153 * m + 2, 5) + 365 * y + _fdiv(y, 4) - _fdiv(y, 100) + _fdiv(y, 400) - 32045;
}

DateTime jdnToGregorian(int jdn) {
  final a = jdn + 32044;
  final b = _fdiv(4 * a + 3, 146097);
  final c = a - _fdiv(146097 * b, 4);
  final d = _fdiv(4 * c + 3, 1461);
  final e = c - _fdiv(1461 * d, 4);
  final m = _fdiv(5 * e + 2, 153);
  final day = e - _fdiv(153 * m + 2, 5) + 1;
  final month = m + 3 - 12 * _fdiv(m, 10);
  final year = 100 * b + d - 4800 + _fdiv(m, 10);
  return DateTime.utc(year, month, day);
}

/// Addis Ababa wall-clock for a UTC instant (returned as a UTC DateTime holding local fields).
DateTime addisLocal(DateTime instant) => instant.toUtc().add(addisOffset);

/// Traditional Ethiopian clock: 07:00 => 1 o'clock (ጠዋት).
({int hour, int minute, String periodAm}) ethiopianClock(int hour24, int minute) {
  final h = _mod(hour24 - 6, 12) == 0 ? 12 : _mod(hour24 - 6, 12);
  final period = hour24 >= 6 && hour24 < 12
      ? 'ጠዋት'
      : hour24 >= 12 && hour24 < 18
          ? 'ከሰዓት'
          : hour24 >= 18
              ? 'ማታ'
              : 'ሌሊት';
  return (hour: h, minute: minute, periodAm: period);
}
