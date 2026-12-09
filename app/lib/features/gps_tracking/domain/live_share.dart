/// Fix 08 — Telegram-style live location: one link, anyone with it follows the truck on a map
/// until it expires or is stopped. The link page shows truck + job number only (no customer data).
class LiveShareLink {
  const LiveShareLink({required this.id, required this.url, required this.expiresAt});
  final String id, url;
  final DateTime expiresAt;
}

enum ShareLength { min15, hour1, hours8, untilJobEnds }

extension ShareLengthX on ShareLength {
  String label() => switch (this) { ShareLength.min15 => '15 minutes', ShareLength.hour1 => '1 hour', ShareLength.hours8 => '8 hours', ShareLength.untilJobEnds => 'Until the job is finished' };
  int? minutes() => switch (this) { ShareLength.min15 => 15, ShareLength.hour1 => 60, ShareLength.hours8 => 480, ShareLength.untilJobEnds => null };
}

/// Where the link can be sent: Telegram's share page, SMS, or copied.
Uri telegramShareUri(String url, String text) => Uri.https('t.me', '/share/url', {'url': url, 'text': text});
Uri smsUri(String url, String text) => Uri(scheme: 'sms', queryParameters: {'body': '$text $url'});

abstract interface class LiveShareRepository {
  Future<LiveShareLink> create({String? vehicleId, String? jobId, ShareLength length = ShareLength.hour1});
  Future<void> stop(String id);
}
