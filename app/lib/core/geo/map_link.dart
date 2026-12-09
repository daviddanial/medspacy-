import 'dart:math' as math;

/// Fix 08 — what the user pastes into the map search → coordinates. Same rules as the server's
/// map-link.ts (kept in step by tests on both sides). Works offline; only short links
/// (maps.app.goo.gl/…) need the server (/geo/resolve) to follow their redirect.
///   • "8.995082, 38.753948" · "8.995082 38.753948" · 8°59'42.3"N 38°45'14.2"E · geo:8.99,38.75
///   • Google (Telegram's shared location is a Google ?q= link), Apple, OpenStreetMap, Waze links
///   • Google Plus Codes: "6GXQ7W2H+5C" or the short "7W2H+5C Addis Ababa" (recovered near Addis)
enum MapInputSource { coordinates, dms, geoUri, google, apple, osm, waze, plusCode, mapLink }

class MapPoint {
  const MapPoint(this.lat, this.lng, this.source);
  final double lat, lng;
  final MapInputSource source;

  /// Shown under the search box: "From a Google Maps link".
  String describe() => switch (source) {
        MapInputSource.coordinates => 'From the coordinates',
        MapInputSource.dms => 'From the coordinates (degrees)',
        MapInputSource.geoUri => 'From a shared location',
        MapInputSource.google => 'From a Google Maps / Telegram link',
        MapInputSource.apple => 'From an Apple Maps link',
        MapInputSource.osm => 'From an OpenStreetMap link',
        MapInputSource.waze => 'From a Waze link',
        MapInputSource.plusCode => 'From the plus code',
        MapInputSource.mapLink => 'From the map link',
      };
}

bool _ok(double lat, double lng) => lat.isFinite && lng.isFinite && lat.abs() <= 90 && lng.abs() <= 180 && !(lat == 0 && lng == 0);

MapPoint? _pair(String? s, MapInputSource src) {
  if (s == null) return null;
  final m = RegExp(r'(-?\d{1,2}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)').firstMatch(Uri.decodeComponent(s.replaceAll('+', ' ')).replaceFirst(RegExp(r'^loc:', caseSensitive: false), ''));
  if (m == null) return null;
  final lat = double.parse(m.group(1)!), lng = double.parse(m.group(2)!);
  return _ok(lat, lng) ? MapPoint(lat, lng, src) : null;
}

// ------------------------------------------------------------------ plus codes (Open Location Code)
const _alpha = '23456789CFGHJMPQRVWX';
const _pairRes = [20.0, 1.0, 0.05, 0.0025, 0.000125];
const addisAbabaCenter = (lat: 9.0192, lng: 38.7525);

({double lat, double lng})? decodePlusCode(String code) {
  final c = code.toUpperCase().replaceAll('+', '').replaceAll(RegExp(r'0+$'), '');
  if (c.length < 8 || c.length > 15 || c.split('').any((ch) => !_alpha.contains(ch))) return null;
  var lat = -90.0, lng = -180.0, latRes = 0.0, lngRes = 0.0;
  for (var i = 0; i < math.min(c.length, 10); i += 2) {
    latRes = lngRes = _pairRes[i ~/ 2];
    lat += _alpha.indexOf(c[i]) * latRes;
    lng += _alpha.indexOf(i + 1 < c.length ? c[i + 1] : '2') * lngRes;
  }
  for (var i = 10; i < c.length; i++) {
    latRes /= 5;
    lngRes /= 4;
    final d = _alpha.indexOf(c[i]);
    lat += (d ~/ 4) * latRes;
    lng += (d % 4) * lngRes;
  }
  return (lat: lat + latRes / 2, lng: lng + lngRes / 2);
}

String encodePlusPrefix(double lat, double lng, int digits) {
  var la = math.min(math.max(lat, -90.0), 89.9999999) + 90, ln = ((lng + 180) % 360 + 360) % 360;
  final out = StringBuffer();
  for (var i = 0; i < digits ~/ 2; i++) {
    final r = _pairRes[i];
    final a = (la / r).floor(), b = (ln / r).floor();
    out
      ..write(_alpha[a])
      ..write(_alpha[b]);
    la -= a * r;
    ln -= b * r;
  }
  return out.toString();
}

({double lat, double lng})? recoverPlusCode(String short, ({double lat, double lng}) near) {
  final s = short.toUpperCase();
  final plus = s.indexOf('+');
  if (plus < 0) return null;
  if (plus >= 8) return decodePlusCode(s);
  final pad = 8 - plus;
  if (pad.isOdd || pad > 6) return null;
  final res = math.pow(20, 2 - pad / 2).toDouble();
  final half = res / 2;
  final refLat = (near.lat / res).floor() * res, refLng = (near.lng / res).floor() * res;
  final p = decodePlusCode(encodePlusPrefix(refLat + half / 2, refLng + half / 2, pad) + s);
  if (p == null) return null;
  var lat = p.lat, lng = p.lng;
  if (near.lat + half < lat && lat - res >= -90) {
    lat -= res;
  } else if (near.lat - half > lat && lat + res <= 90) {
    lat += res;
  }
  if (near.lng + half < lng) {
    lng -= res;
  } else if (near.lng - half > lng) {
    lng += res;
  }
  return (lat: lat, lng: lng);
}

// ------------------------------------------------------------------ the parser
MapPoint? parseMapInput(String raw, {({double lat, double lng}) near = addisAbabaCenter}) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  final geo = RegExp(r'geo:(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)', caseSensitive: false).firstMatch(text);
  if (geo != null && _ok(double.parse(geo.group(1)!), double.parse(geo.group(2)!))) return MapPoint(double.parse(geo.group(1)!), double.parse(geo.group(2)!), MapInputSource.geoUri);

  final urlMatch = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(text);
  if (urlMatch != null) {
    final u = Uri.tryParse(urlMatch.group(0)!);
    if (u != null) {
      final host = u.host.toLowerCase();
      final full = Uri.decodeFull(u.toString());
      final src = RegExp(r'google|goo\.gl').hasMatch(host)
          ? MapInputSource.google
          : host.contains('apple')
              ? MapInputSource.apple
              : RegExp(r'openstreetmap|osm\.org').hasMatch(host)
                  ? MapInputSource.osm
                  : host.contains('waze')
                      ? MapInputSource.waze
                      : MapInputSource.mapLink;
      final d34 = RegExp(r'!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)').firstMatch(full);
      if (d34 != null && _ok(double.parse(d34.group(1)!), double.parse(d34.group(2)!))) return MapPoint(double.parse(d34.group(1)!), double.parse(d34.group(2)!), src);
      final ml = double.tryParse(u.queryParameters['mlat'] ?? ''), mo = double.tryParse(u.queryParameters['mlon'] ?? '');
      if (ml != null && mo != null && _ok(ml, mo)) return MapPoint(ml, mo, src);
      for (final k in const ['q', 'query', 'll', 'destination', 'daddr', 'sll', 'center', 'saddr']) {
        final p = _pair(u.queryParameters[k], src);
        if (p != null) return p;
      }
      final path = RegExp(r'/(?:place|search|dir)/+(-?\d{1,2}\.\d+)\s*,\s*\+?\s*(-?\d{1,3}\.\d+)').firstMatch(full);
      if (path != null && _ok(double.parse(path.group(1)!), double.parse(path.group(2)!))) return MapPoint(double.parse(path.group(1)!), double.parse(path.group(2)!), src);
      final at = RegExp(r'@(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)').firstMatch(full);
      if (at != null && _ok(double.parse(at.group(1)!), double.parse(at.group(2)!))) return MapPoint(double.parse(at.group(1)!), double.parse(at.group(2)!), src);
      final hash = RegExp(r'map=\d+/(-?\d+(?:\.\d+)?)/(-?\d+(?:\.\d+)?)').firstMatch(u.fragment);
      if (hash != null && _ok(double.parse(hash.group(1)!), double.parse(hash.group(2)!))) return MapPoint(double.parse(hash.group(1)!), double.parse(hash.group(2)!), src);
      final pc = RegExp(r'\b([23456789CFGHJMPQRVWX]{4,8}\+[23456789CFGHJMPQRVWX]{2,7})', caseSensitive: false).firstMatch(full);
      if (pc != null) {
        final p = recoverPlusCode(pc.group(1)!, near);
        if (p != null) return MapPoint(p.lat, p.lng, MapInputSource.plusCode);
      }
      return null; // short link or a place without coordinates → server /geo/resolve
    }
  }

  final pc = RegExp(r'\b([23456789CFGHJMPQRVWX]{2,8}\+[23456789CFGHJMPQRVWX]{0,7})', caseSensitive: false).firstMatch(text);
  if (pc != null) {
    final p = recoverPlusCode(pc.group(1)!, near);
    if (p != null && _ok(p.lat, p.lng)) return MapPoint(p.lat, p.lng, MapInputSource.plusCode);
  }

  final dms = RegExp(r'''(\d{1,2})[°\s]+(\d{1,2})['′\s]+(\d{1,2}(?:\.\d+)?)["″]?\s*([NS])[\s,]+(\d{1,3})[°\s]+(\d{1,2})['′\s]+(\d{1,2}(?:\.\d+)?)["″]?\s*([EW])''', caseSensitive: false).firstMatch(text);
  if (dms != null) {
    double v(int i) => (double.parse(dms.group(i)!) + double.parse(dms.group(i + 1)!) / 60 + double.parse(dms.group(i + 2)!) / 3600) * (RegExp('[SW]', caseSensitive: false).hasMatch(dms.group(i + 3)!) ? -1 : 1);
    final lat = v(1), lng = v(5);
    if (_ok(lat, lng)) return MapPoint(double.parse(lat.toStringAsFixed(6)), double.parse(lng.toStringAsFixed(6)), MapInputSource.dms);
  }

  final m = RegExp(r'(-?\d{1,2}\.\d{3,})\s*[,;\s]\s*(-?\d{1,3}\.\d{3,})').firstMatch(text);
  if (m != null && _ok(double.parse(m.group(1)!), double.parse(m.group(2)!))) return MapPoint(double.parse(m.group(1)!), double.parse(m.group(2)!), MapInputSource.coordinates);
  return null;
}

/// A link the server must follow (no coordinates in it yet).
bool looksLikeMapLink(String raw) => RegExp(r'https?://\S*(goo\.gl|google\.|apple\.com|waze\.com|g\.co)', caseSensitive: false).hasMatch(raw);
