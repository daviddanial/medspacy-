/// Mirrors backend modules/completion/completion-evidence.ts. The server is authoritative; the app
/// uses these rules only to guide the user before sending.
enum ConfirmationMethod { mapLocationMatch, phoneCallCustomer, phoneCallDriver, customerOtp, photoEvidence, siteVisit, other }

extension ConfirmationMethodX on ConfirmationMethod {
  String toApi() => switch (this) {
        ConfirmationMethod.mapLocationMatch => 'MAP_LOCATION_MATCH',
        ConfirmationMethod.phoneCallCustomer => 'PHONE_CALL_CUSTOMER',
        ConfirmationMethod.phoneCallDriver => 'PHONE_CALL_DRIVER',
        ConfirmationMethod.customerOtp => 'CUSTOMER_OTP',
        ConfirmationMethod.photoEvidence => 'PHOTO_EVIDENCE',
        ConfirmationMethod.siteVisit => 'SITE_VISIT',
        ConfirmationMethod.other => 'OTHER',
      };

  String label() => switch (this) {
        ConfirmationMethod.mapLocationMatch => 'Map: driver pin is at the destination',
        ConfirmationMethod.phoneCallCustomer => 'I called the customer — confirmed',
        ConfirmationMethod.phoneCallDriver => 'I called the driver',
        ConfirmationMethod.customerOtp => 'Customer gave the delivery code',
        ConfirmationMethod.photoEvidence => 'Photos / signed delivery note',
        ConfirmationMethod.siteVisit => 'Seen on site (supervisor / me)',
        ConfirmationMethod.other => 'Other (explain)',
      };

  bool get isPhoneCall => this == ConfirmationMethod.phoneCallCustomer || this == ConfirmationMethod.phoneCallDriver;
}

const flagText = {
  'NO_DESTINATION_PIN': 'Destination has no map pin',
  'FAR_FROM_DESTINATION': 'Driver pin is far from the destination',
  'PIN_MOVED_FROM_GPS': 'Driver moved the pin away from the phone GPS',
  'NO_GPS_FIX': 'Phone had no GPS fix (pin placed by hand)',
  'LOW_GPS_ACCURACY': 'GPS accuracy was poor',
  'STALE_GPS_FIX': 'GPS fix was old',
  'MOCK_LOCATION': 'Fake-location app detected',
  'LEGACY_SUBMISSION': 'Finished in the old app — no location evidence',
  'STEPS_SKIPPED': 'Driver finished before marking "Arrived at destination"',
};

List<ConfirmationMethod> methodsWithoutNote(List<String> flags) => flags.isEmpty
    ? const [ConfirmationMethod.mapLocationMatch, ConfirmationMethod.phoneCallCustomer, ConfirmationMethod.customerOtp, ConfirmationMethod.photoEvidence, ConfirmationMethod.siteVisit]
    : const [ConfirmationMethod.phoneCallCustomer, ConfirmationMethod.customerOtp, ConfirmationMethod.siteVisit];

String? confirmationProblem({required List<String> flags, required ConfirmationMethod? method, required String notes, required String calledNumber, required bool hasPhotos}) {
  if (method == null) return 'Choose how you verified the completion.';
  if (method == ConfirmationMethod.mapLocationMatch && flags.isNotEmpty) return 'The map does not prove completion here. Call the customer or use another method.';
  if (method == ConfirmationMethod.photoEvidence && !hasPhotos) return 'No photos were submitted.';
  if (method.isPhoneCall && !RegExp(r'^\+?\d{9,15}$').hasMatch(calledNumber.trim())) return 'Enter the number you called.';
  if (!methodsWithoutNote(flags).contains(method) && notes.trim().length < 10) return 'Explain how you verified it (at least 10 characters).';
  return null;
}

class PendingCompletion {
  const PendingCompletion({
    required this.jobId, required this.jobNumber, required this.customerName, required this.customerPhone,
    required this.pinLat, required this.pinLng, required this.flags,
    this.driverName, this.driverPhone, this.destLat, this.destLng, this.destRadiusM = 300, this.destAddress,
    this.gpsLat, this.gpsLng, this.gpsAccuracyM, this.distanceToDestinationM, this.recipientName, this.note, this.photoCount = 0, this.waitingMinutes,
  });

  final String jobId, jobNumber, customerName, customerPhone;
  final String? driverName, driverPhone, destAddress, recipientName, note;
  final double pinLat, pinLng;
  final double? destLat, destLng, gpsLat, gpsLng, gpsAccuracyM;
  final int destRadiusM, photoCount;
  final int? distanceToDestinationM, waitingMinutes;
  final List<String> flags;

  factory PendingCompletion.fromJson(Map<String, dynamic> j) {
    double? d(Object? v) => v == null ? null : double.tryParse('$v');
    final c = (j['completion'] as Map).cast<String, dynamic>();
    final dest = (j['destination'] as Map?)?.cast<String, dynamic>();
    final cust = (j['customer'] as Map).cast<String, dynamic>();
    final drv = (j['driver'] as Map?)?.cast<String, dynamic>();
    return PendingCompletion(
      jobId: j['jobId'] as String, jobNumber: j['number'] as String,
      customerName: cust['fullName'] as String, customerPhone: cust['primaryPhone'] as String,
      driverName: drv?['fullName'] as String?, driverPhone: drv?['phone'] as String?,
      destLat: d(dest?['latitude']), destLng: d(dest?['longitude']), destRadiusM: (dest?['geofenceRadiusM'] as int?) ?? 300, destAddress: dest?['addressText'] as String?,
      pinLat: d(c['pinLat'])!, pinLng: d(c['pinLng'])!, gpsLat: d(c['gpsLat']), gpsLng: d(c['gpsLng']), gpsAccuracyM: d(c['gpsAccuracyM']),
      distanceToDestinationM: c['distanceToDestinationM'] as int?, flags: (c['flags'] as List).cast<String>(),
      recipientName: c['recipientName'] as String?, note: c['note'] as String?, photoCount: (c['photoKeys'] as List?)?.length ?? 0,
      waitingMinutes: j['waitingMinutes'] as int?,
    );
  }
}

abstract interface class CompletionRepository {
  /// Driver: queued in the outbox (works offline), idempotent on the operation id.
  Future<void> submit(String jobId, {required double pinLat, required double pinLng, required bool pinMoved, ({double lat, double lng, double accuracyM, DateTime at, bool isMock})? gpsFix, String? recipientName, String? note});
  Future<List<PendingCompletion>> pending();
  Future<void> confirm(String jobId, {required ConfirmationMethod method, String? notes, String? calledNumber});
  Future<void> reject(String jobId, String reason);
}
