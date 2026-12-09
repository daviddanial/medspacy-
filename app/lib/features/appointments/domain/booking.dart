import '../../../core/money/money.dart';
import '../../booking_calendar/domain/availability.dart';
import '../../locations/domain/picked_location.dart';
import '../../reports/domain/period_report.dart' show ymd;

/// Fix 05 (A) — the New booking form (full screen, replaces the cramped dialog).
class CustomerLite {
  const CustomerLite({required this.id, required this.name, required this.phone, this.code});
  final String id, name, phone;
  final String? code;

  factory CustomerLite.fromJson(Map<String, dynamic> j) =>
      CustomerLite(id: j['id'] as String, name: j['fullName'] as String, phone: j['primaryPhone'] as String, code: j['code'] as String?);
}

enum CustomerType { residential, office }

/// "0911 22 33 44", "911223344", "+251 911-223344" → "+251911223344"; null when it is not an
/// Ethiopian mobile/landline-style 9-digit number starting with 7 or 9 (same rule as the server).
String? normalizeEthiopianPhone(String input) {
  final d = input.replaceAll(RegExp(r'[\s\-()]'), '');
  final m = RegExp(r'^(?:\+?251|0)?([79]\d{8})$').firstMatch(d);
  return m == null ? null : '+251${m.group(1)}';
}

/// Which half-days: morning, afternoon or both (= full day).
enum SlotChoice { morning, afternoon, fullDay }

extension SlotChoiceX on SlotChoice {
  Set<SlotPart> get parts => switch (this) {
        SlotChoice.morning => {SlotPart.morning},
        SlotChoice.afternoon => {SlotPart.afternoon},
        SlotChoice.fullDay => {SlotPart.morning, SlotPart.afternoon},
      };
  String label() => switch (this) { SlotChoice.morning => 'Morning', SlotChoice.afternoon => 'Afternoon', SlotChoice.fullDay => 'Full day' };

  static SlotChoice fromParts(Iterable<SlotPart> p) {
    final s = p.toSet();
    if (s.length == 2) return SlotChoice.fullDay;
    return s.contains(SlotPart.afternoon) ? SlotChoice.afternoon : SlotChoice.morning;
  }
}

/// Is this truck free for every chosen half-day on the day board? (The server re-checks every day
/// of a multi-day booking inside the reservation transaction — this is only for the list.)
bool vehicleFreeFor(VehicleDay v, SlotChoice c) => c.parts.every((p) => v.slot(p) is FreeSlot);

class BookingDraft {
  const BookingDraft({required this.customerId, required this.date, required this.slot, required this.days, required this.vehicleId, required this.pickup, required this.destination, required this.price, this.notes, this.acknowledgeWarnings = false});
  final String customerId, vehicleId;
  final DateTime date; // calendar date (UTC midnight holder)
  final SlotChoice slot;
  final int days;
  final PickedLocation pickup, destination;
  final Money price;
  final String? notes;
  final bool acknowledgeWarnings;

  BookingDraft acknowledged() => BookingDraft(customerId: customerId, date: date, slot: slot, days: days, vehicleId: vehicleId, pickup: pickup, destination: destination, price: price, notes: notes, acknowledgeWarnings: true);

  Map<String, dynamic> toApi() => {
        'customerId': customerId,
        'slot': {'vehicleId': vehicleId, 'date': ymd(date), 'parts': [for (final p in SlotPart.values) if (slot.parts.contains(p)) p.toApi()], 'days': days},
        'pickup': pickup.toApi(),
        'destination': destination.toApi(),
        'estimatedPrice': price.toApi(),
        if (notes != null && notes!.trim().isNotEmpty) 'notes': notes!.trim(),
        if (acknowledgeWarnings) 'acknowledgeWarnings': true,
      };
}

class CreatedBooking {
  const CreatedBooking({required this.id, required this.number});
  final String id, number;
}

abstract interface class BookingRepository {
  Future<List<CustomerLite>> searchCustomers(String query);
  Future<CustomerLite> createCustomer({required String name, required String phone, required CustomerType type});
  Future<CreatedBooking> create(BookingDraft draft);
}
