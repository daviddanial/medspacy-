import '../../../core/money/money.dart';
import '../../booking_calendar/domain/availability.dart';
import '../../locations/domain/picked_location.dart';
import '../../reports/domain/period_report.dart' show ymd;
import 'booking.dart';

/// Fix 14 — the office opens a booking and edits it (another day / truck / half-day, price,
/// customer name and phone, pickup, destination, notes) or deletes it.

PinSource _pinSource(Object? s) => switch (s) { 'SEARCH_RESULT' => PinSource.searchResult, 'DEVICE_GPS' => PinSource.deviceGps, _ => PinSource.mapPin };

PickedLocation _place(Map<String, dynamic> j) => PickedLocation(
      addressText: j['addressText'] as String? ?? '',
      lat: (j['latitude'] as num?)?.toDouble() ?? 0, lng: (j['longitude'] as num?)?.toDouble() ?? 0,
      source: _pinSource(j['pinSource']),
    );

/// `GET /appointments/:id` — the current values the Edit screen starts from.
class AppointmentDetails {
  const AppointmentDetails({
    required this.id, required this.number, required this.status, required this.start, required this.customerName, required this.customerPhone,
    required this.price, required this.pickup, required this.destination, required this.date, this.notes, this.vehicleId, this.slot = SlotChoice.morning,
    this.days = 1, this.jobNumber, this.driver, this.canEdit = true, this.canDelete = true, this.lockedReason,
  });
  final String id, number, status, customerName, customerPhone;
  final DateTime start; // canonical instant
  final DateTime date; // Addis calendar date of the (first) day, UTC-midnight holder
  final Money price;
  final PickedLocation pickup, destination;
  final String? notes, vehicleId, jobNumber, driver, lockedReason;
  final SlotChoice slot;
  final int days;
  final bool canEdit, canDelete;

  bool get confirmed => status == 'CONFIRMED' || status == 'CONVERTED_TO_JOB';

  factory AppointmentDetails.fromJson(Map<String, dynamic> j) {
    final slot = (j['slot'] as Map?)?.cast<String, dynamic>();
    final customer = (j['customer'] as Map).cast<String, dynamic>();
    final day = DateTime.parse('${slot?['date'] ?? j['date']}T00:00:00Z');
    return AppointmentDetails(
      id: j['id'] as String, number: j['number'] as String, status: j['status'] as String,
      start: DateTime.parse(j['start'] as String),
      customerName: customer['fullName'] as String, customerPhone: customer['primaryPhone'] as String? ?? '',
      price: Money.parse(j['estimatedPrice'] as String?),
      pickup: _place((j['pickup'] as Map).cast<String, dynamic>()), destination: _place((j['destination'] as Map).cast<String, dynamic>()),
      notes: j['notes'] as String?, date: day,
      vehicleId: slot?['vehicleId'] as String?,
      slot: slot == null ? SlotChoice.morning : SlotChoiceX.fromParts([for (final p in (slot['parts'] as List)) p == 'AFTERNOON' ? SlotPart.afternoon : SlotPart.morning]),
      days: slot?['days'] as int? ?? 1,
      jobNumber: (j['job'] as Map?)?['number'] as String?,
      driver: j['driver'] as String?,
      canEdit: j['canEdit'] as bool? ?? true, canDelete: j['canDelete'] as bool? ?? true, lockedReason: j['lockedReason'] as String?,
    );
  }
}

/// Only what changed is sent (`PATCH /appointments/:id`).
class AppointmentPatch {
  const AppointmentPatch({this.date, this.slot, this.days, this.vehicleId, this.price, this.customerName, this.customerPhone, this.pickup, this.destination, this.notes, this.confirmed, this.reason});
  final DateTime? date;
  final SlotChoice? slot;
  final int? days;
  final String? vehicleId, customerName, customerPhone, notes, reason;
  final Money? price;
  final PickedLocation? pickup, destination;
  final bool? confirmed;

  bool get moves => vehicleId != null;
  bool get isEmpty => !moves && price == null && customerName == null && customerPhone == null && pickup == null && destination == null && notes == null;

  /// Compare the form with the booking as it was; null fields = unchanged.
  static AppointmentPatch diff(AppointmentDetails was, {
    required DateTime date, required SlotChoice slot, required int days, required String? vehicleId, required Money price,
    required String customerName, required String customerPhone, required PickedLocation pickup, required PickedLocation destination,
    required String notes, bool? confirmed, String? reason,
  }) {
    final moved = vehicleId != null && (date != was.date || slot != was.slot || days != was.days || vehicleId != was.vehicleId);
    bool samePlace(PickedLocation a, PickedLocation b) => a.addressText == b.addressText && a.lat == b.lat && a.lng == b.lng;
    final phone = normalizeEthiopianPhone(customerPhone) ?? customerPhone.trim();
    return AppointmentPatch(
      date: moved ? date : null, slot: moved ? slot : null, days: moved ? days : null, vehicleId: moved ? vehicleId : null,
      price: price == was.price ? null : price,
      customerName: customerName.trim() == was.customerName ? null : customerName.trim(),
      customerPhone: phone == was.customerPhone ? null : phone,
      pickup: samePlace(pickup, was.pickup) ? null : pickup,
      destination: samePlace(destination, was.destination) ? null : destination,
      notes: notes.trim() == (was.notes ?? '') ? null : notes.trim(),
      confirmed: moved ? confirmed : null, reason: reason,
    );
  }

  Map<String, dynamic> toApi() => {
        if (moves) 'slot': {'vehicleId': vehicleId, 'date': ymd(date!), 'parts': [for (final p in SlotPart.values) if (slot!.parts.contains(p)) p.toApi()], 'days': days ?? 1},
        if (price != null) 'estimatedPrice': price!.toApi(),
        if (customerName != null) 'customerName': customerName,
        if (customerPhone != null) 'customerPhone': customerPhone,
        if (pickup != null) 'pickup': pickup!.toApi(),
        if (destination != null) 'destination': destination!.toApi(),
        if (notes != null) 'notes': notes!.isEmpty ? null : notes,
        if (moves && confirmed != null) 'confirmed': confirmed,
        if (reason != null && reason!.trim().isNotEmpty) 'reason': reason!.trim(),
      };
}

/// What the server answered to an edit.
typedef EditResult = ({String number, bool driverReleased, String? jobNumber});

abstract interface class AppointmentEditRepository {
  Future<AppointmentDetails> details(String appointmentId);
  Future<EditResult> update(String appointmentId, AppointmentPatch patch);
  Future<void> delete(String appointmentId, String reason);
}
