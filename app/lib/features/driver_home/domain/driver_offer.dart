/// A booking (appointment) or a driverless job offered to this driver.
///
/// Fix 13 — every open booking is visible to all drivers; the first to accept
/// takes it. Fix 14 — only bookings for **today** (Addis) are listed, and only
/// once the office has confirmed them. The server sends the fields below; prices
/// and customer phone numbers are deliberately not included before acceptance.
class DriverOffer {
  const DriverOffer({
    required this.kind,
    required this.id,
    required this.number,
    required this.customer,
    required this.start,
    required this.end,
    required this.pickup,
    required this.destination,
    required this.confirmed,
    required this.mine,
    this.vehicle,
    this.clash,
  });

  final String kind; // APPOINTMENT | JOB
  final String id;
  final String number;
  final String customer;
  final DateTime start;
  final DateTime end;
  final String pickup;
  final String destination;
  final bool confirmed;
  final bool mine;
  final String? vehicle;
  final String? clash;

  factory DriverOffer.fromJson(Map<String, dynamic> j) => DriverOffer(
        kind: (j['kind'] as String?) ?? 'APPOINTMENT',
        id: j['id'] as String,
        number: j['number'] as String,
        customer: (j['customer'] as String?) ?? '',
        start: DateTime.parse(j['start'] as String),
        end: DateTime.parse(j['end'] as String),
        pickup: (j['pickup'] as String?) ?? '',
        destination: (j['destination'] as String?) ?? '',
        confirmed: j['confirmed'] == true,
        mine: j['mine'] == true,
        vehicle: j['vehicle'] as String?,
        clash: j['clash'] as String?,
      );
}

/// Result of accepting an offer. A confirmed appointment becomes a job at once.
typedef AcceptResult = ({bool isJob, String? jobNumber});

abstract interface class DriverOfferRepository {
  Future<List<DriverOffer>> offers();
  Future<AcceptResult> accept(DriverOffer offer);
  Future<void> giveBack({required String kind, required String id});
}
