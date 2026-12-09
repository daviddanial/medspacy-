import '../../../core/calendar/ethiopian_date.dart';
import '../../../core/money/money.dart';

enum SlotPart { morning, afternoon }

extension SlotPartApi on SlotPart {
  String toApi() => this == SlotPart.morning ? 'MORNING' : 'AFTERNOON';
  String labelEn() => this == SlotPart.morning ? 'Morning' : 'Afternoon';
  String labelAm() => this == SlotPart.morning ? 'ጠዋት' : 'ከሰዓት';
}

/// FREE = nothing booked, PARTIAL = some slots booked, FULL = every usable slot booked,
/// NO_CAPACITY = no truck available (all blocked / none active).
enum DayLevel { free, partial, full, noCapacity }

DayLevel dayLevelFromApi(String s) => switch (s) { 'FREE' => DayLevel.free, 'PARTIAL' => DayLevel.partial, 'FULL' => DayLevel.full, _ => DayLevel.noCapacity };

/// Fix 06 — appointments of a day (not cancelled), incl. those that are NOT on a truck yet.
class DayAppointmentCounts {
  const DayAppointmentCounts({this.total = 0, this.waiting = 0, this.needsTruck = 0});
  final int total, waiting, needsTruck;
  static const none = DayAppointmentCounts();
  factory DayAppointmentCounts.fromJson(Map<String, dynamic>? j) =>
      j == null ? none : DayAppointmentCounts(total: j['total'] as int, waiting: j['waiting'] as int, needsTruck: j['needsTruck'] as int);
}

class DayHeat {
  const DayHeat({required this.date, required this.level, required this.ratio, required this.capacityMorning, required this.capacityAfternoon, required this.freeMorning, required this.freeAfternoon, this.appointments = DayAppointmentCounts.none});
  final DateTime date; // Gregorian calendar date (UTC midnight holder)
  final DayLevel level;
  final double ratio; // booked share 0..1
  final int capacityMorning, capacityAfternoon, freeMorning, freeAfternoon;
  final DayAppointmentCounts appointments;

  int get capacity => capacityMorning + capacityAfternoon;
  int get free => freeMorning + freeAfternoon;
  bool get morningFull => capacityMorning > 0 && freeMorning == 0;
  bool get afternoonFull => capacityAfternoon > 0 && freeAfternoon == 0;

  factory DayHeat.fromJson(Map<String, dynamic> j) {
    final cap = (j['capacity'] as Map).cast<String, dynamic>();
    final free = (j['free'] as Map).cast<String, dynamic>();
    return DayHeat(
      date: DateTime.parse('${j['date']}T00:00:00Z'),
      level: dayLevelFromApi(j['level'] as String),
      ratio: (j['ratio'] as num).toDouble(),
      capacityMorning: cap['MORNING'] as int, capacityAfternoon: cap['AFTERNOON'] as int,
      freeMorning: free['MORNING'] as int, freeAfternoon: free['AFTERNOON'] as int,
      appointments: DayAppointmentCounts.fromJson((j['appointments'] as Map?)?.cast<String, dynamic>()),
    );
  }
}

sealed class SlotState {
  const SlotState();
}

class FreeSlot extends SlotState {
  const FreeSlot();
}

class BlockedSlot extends SlotState {
  const BlockedSlot(this.reason);
  final String reason;
}

class BookedSlot extends SlotState {
  const BookedSlot({required this.appointmentId, required this.number, required this.customer, required this.status, this.jobNumber});
  final String appointmentId, number, customer, status;
  final String? jobNumber;
}

SlotState slotStateFromJson(Map<String, dynamic> j) => switch (j['state']) {
      'BOOKED' => BookedSlot(appointmentId: j['appointmentId'] as String, number: j['number'] as String, customer: j['customer'] as String, status: j['status'] as String, jobNumber: j['jobNumber'] as String?),
      'BLOCKED' => BlockedSlot(j['reason'] as String),
      _ => const FreeSlot(),
    };

class VehicleDay {
  const VehicleDay({required this.vehicleId, required this.registration, required this.name, required this.morning, required this.afternoon});
  final String vehicleId, registration, name;
  final SlotState morning, afternoon;
  SlotState slot(SlotPart p) => p == SlotPart.morning ? morning : afternoon;
}

/// Fix 06 — one appointment card under the truck board (same content as the Appointments list).
class DayAppointment {
  const DayAppointment({
    required this.id, required this.number, required this.status, required this.customer, required this.phone, required this.start,
    required this.pickup, required this.destination, required this.price, required this.trucks, required this.needsTruck,
    required this.suggestedParts, required this.canConfirm, required this.canAssignTruck, this.jobId, this.jobNumber, this.continuesFromEarlierDay = false, this.autoClosed,
    this.driver, this.waitingForDriver = false, this.driverOffer, this.canEdit = false, this.canDelete = false,
  });
  /// Fix 14: when the drivers get it — TAKEN | TODAY | ON_ITS_DAY | NEEDS_CONFIRM | null (closed)
  final String? driverOffer;
  /// Fix 14: the office may edit / delete it (not started yet)
  final bool canEdit, canDelete;
  /// Fix 13: the driver who accepted it (null = nobody yet); waitingForDriver = sent to all drivers, none accepted
  final String? driver;
  final bool waitingForDriver;
  /// Fix 08: AUTO_CANCELLED_NOT_STARTED | AUTO_COMPLETED_DAY_PASSED | AUTO_CONFIRMED_DAY_PASSED
  final String? autoClosed;
  final String id, number, status, customer, phone, pickup, destination;
  final DateTime start; // canonical instant
  final Money price;
  final String? jobId, jobNumber;
  final List<({String vehicleId, String registration, String name, SlotPart part})> trucks;
  final bool needsTruck, canConfirm, canAssignTruck, continuesFromEarlierDay;
  final Set<SlotPart> suggestedParts;

  bool get isClosed => status == 'CANCELLED' || status == 'COMPLETED';

  factory DayAppointment.fromJson(Map<String, dynamic> j) {
    SlotPart part(Object? p) => p == 'AFTERNOON' ? SlotPart.afternoon : SlotPart.morning;
    final job = (j['job'] as Map?)?.cast<String, dynamic>();
    final actions = (j['actions'] as Map).cast<String, dynamic>();
    return DayAppointment(
      id: j['id'] as String, number: j['number'] as String, status: j['status'] as String,
      customer: j['customer'] as String, phone: j['phone'] as String? ?? '',
      start: DateTime.parse((j['schedule'] as Map)['utc'] as String),
      pickup: j['pickup'] as String? ?? '', destination: j['destination'] as String? ?? '',
      price: Money.parse(j['estimatedPrice'] as String?),
      jobId: job?['id'] as String?, jobNumber: job?['number'] as String?,
      trucks: [
        for (final t in (j['trucks'] as List).cast<Map<String, dynamic>>())
          (vehicleId: t['vehicleId'] as String, registration: t['registrationNumber'] as String, name: t['name'] as String, part: part(t['part'])),
      ],
      needsTruck: j['needsTruck'] as bool,
      suggestedParts: {for (final p in (j['suggestedParts'] as List? ?? const ['MORNING', 'AFTERNOON'])) part(p)},
      canConfirm: actions['confirm'] as bool, canAssignTruck: actions['assignTruck'] as bool,
      continuesFromEarlierDay: j['continuesFromEarlierDay'] as bool? ?? false,
      autoClosed: j['autoClosed'] as String?,
      driver: j['driver'] as String?,
      waitingForDriver: j['waitingForDriver'] as bool? ?? false,
      driverOffer: j['driverOffer'] as String?,
      canEdit: actions['edit'] as bool? ?? false, canDelete: actions['delete'] as bool? ?? false,
    );
  }
}

class DayBoard {
  const DayBoard({required this.date, required this.vehicles, this.morningWindow = '07:00–12:30', this.afternoonWindow = '13:00–18:30', this.appointments = const []});
  final DateTime date;
  final List<VehicleDay> vehicles;
  final List<DayAppointment> appointments; // Fix 06
  final String morningWindow, afternoonWindow;

  factory DayBoard.fromJson(Map<String, dynamic> j) {
    final w = (j['windows'] as Map?)?.cast<String, dynamic>();
    String win(String k) => w == null ? '' : '${(w[k] as Map)['start']}–${(w[k] as Map)['end']}';
    return DayBoard(
      date: DateTime.parse('${j['date']}T00:00:00Z'),
      morningWindow: w == null ? '07:00–12:30' : win('MORNING'),
      afternoonWindow: w == null ? '13:00–18:30' : win('AFTERNOON'),
      appointments: ((j['appointments'] as List?) ?? const []).cast<Map<String, dynamic>>().map(DayAppointment.fromJson).toList(),
      vehicles: (j['vehicles'] as List).cast<Map<String, dynamic>>().map((v) {
        final s = (v['slots'] as Map).cast<String, dynamic>();
        return VehicleDay(
          vehicleId: v['vehicleId'] as String, registration: v['registrationNumber'] as String, name: v['name'] as String,
          morning: slotStateFromJson((s['MORNING'] as Map).cast<String, dynamic>()),
          afternoon: slotStateFromJson((s['AFTERNOON'] as Map).cast<String, dynamic>()),
        );
      }).toList(),
    );
  }
}

enum CalendarMode { ethiopian, gregorian }

/// A month on screen. Ethiopian months are 1..13 (Pagume = 13).
class MonthKey {
  const MonthKey(this.mode, this.year, this.month);
  final CalendarMode mode;
  final int year, month;

  MonthKey next() => mode == CalendarMode.ethiopian
      ? (month == 13 ? MonthKey(mode, year + 1, 1) : MonthKey(mode, year, month + 1))
      : (month == 12 ? MonthKey(mode, year + 1, 1) : MonthKey(mode, year, month + 1));
  MonthKey previous() => mode == CalendarMode.ethiopian
      ? (month == 1 ? MonthKey(mode, year - 1, 13) : MonthKey(mode, year, month - 1))
      : (month == 1 ? MonthKey(mode, year - 1, 12) : MonthKey(mode, year, month - 1));

  /// The month (in [mode]) that contains [date].
  static MonthKey containing(DateTime date, CalendarMode mode) {
    if (mode == CalendarMode.gregorian) return MonthKey(mode, date.year, date.month);
    final e = EthiopianDate.fromGregorian(date);
    return MonthKey(mode, e.year, e.month);
  }

  /// Gregorian dates of this month, in order.
  List<DateTime> days() {
    if (mode == CalendarMode.gregorian) {
      final n = DateTime.utc(year, month + 1, 0).day;
      return [for (var d = 1; d <= n; d++) DateTime.utc(year, month, d)];
    }
    final first = EthiopianDate(year, month, 1).toGregorian();
    return [for (var i = 0; i < EthiopianDate.daysInMonth(year, month); i++) first.add(Duration(days: i))];
  }

  String title(String locale) => mode == CalendarMode.ethiopian
      ? '${(locale == 'am' ? ethiopianMonthsAm : ethiopianMonthsEn)[month - 1]} $year'
      : '${const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][month - 1]} $year';

  @override
  bool operator ==(Object other) => other is MonthKey && other.mode == mode && other.year == year && other.month == month;
  @override
  int get hashCode => Object.hash(mode, year, month);
}

/// Month grid rows (7 columns, Monday first by default). `null` = empty cell before day 1 / after the last day.
List<List<DateTime?>> monthGrid(MonthKey m, {int firstWeekday = DateTime.monday}) {
  final days = m.days();
  final lead = (days.first.weekday - firstWeekday + 7) % 7;
  final cells = <DateTime?>[...List.filled(lead, null), ...days];
  while (cells.length % 7 != 0) {
    cells.add(null);
  }
  return [for (var i = 0; i < cells.length; i += 7) cells.sublist(i, i + 7)];
}

abstract interface class AvailabilityRepository {
  Future<Map<DateTime, DayHeat>> month(MonthKey m);
  Future<DayBoard> day(DateTime date);
  /// Fix 06 — the card actions.
  Future<void> confirmAppointment(String appointmentId);
  Future<void> assignTruck(String appointmentId, String vehicleId);
}
