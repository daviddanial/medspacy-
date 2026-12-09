/**
 * Fix 08 (C) — turn whatever the user pastes into coordinates (PURE, unit-tested; the app has the
 * same parser in Dart so it works offline). Understands:
 *   • "8.995082, 38.753948" · "8.995082 38.753948" · DMS 8°59'42.3"N 38°45'14.2"E
 *   • geo:8.99,38.75?q=…   (Android share)
 *   • Google Maps: ?q= / ?query= / ?ll= / ?destination= / /place/…/@lat,lng / !3dLAT!4dLNG / /search/lat,+lng
 *     (Telegram's shared-location link is a Google ?q= link)
 *   • Apple Maps: ?ll= / ?q=lat,lng / ?sll= / ?daddr=
 *   • OpenStreetMap: ?mlat=&mlon= / #map=z/lat/lng · Waze: ?ll=
 *   • Google Plus Codes: full "6GXQ7W2H+5C" or short "7W2H+5C Addis Ababa" (recovered near `near`)
 * Short links (maps.app.goo.gl/…) have no coordinates until followed — see needsResolve().
 */
export interface LatLng { lat: number; lng: number }
export interface Parsed extends LatLng { source: 'COORDINATES' | 'DMS' | 'GEO_URI' | 'GOOGLE' | 'APPLE' | 'OSM' | 'WAZE' | 'PLUS_CODE' | 'MAP_LINK' }

const ok = (lat: number, lng: number) => Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0);
const pair = (s: string | null | undefined): LatLng | null => {
  if (!s) return null;
  const m = decodeURIComponent(s.replace(/\+/g, ' ')).replace(/^loc:/i, '').match(/(-?\d{1,2}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)/);
  if (!m) return null;
  const lat = Number(m[1]), lng = Number(m[2]);
  return ok(lat, lng) ? { lat, lng } : null;
};

// ------------------------------------------------------------------ Open Location Code (plus codes)
const ALPHA = '23456789CFGHJMPQRVWX';
const PAIR_RES = [20, 1, 0.05, 0.0025, 0.000125];

export function decodePlusCode(code: string): LatLng | null {
  const c = code.toUpperCase().replace('+', '').replace(/0+$/, '');
  if (c.length < 8 || c.length > 15 || [...c].some((ch) => !ALPHA.includes(ch))) return null;
  let lat = -90, lng = -180, latRes = 0, lngRes = 0;
  for (let i = 0; i < Math.min(c.length, 10); i += 2) {
    latRes = lngRes = PAIR_RES[i / 2]!;
    lat += ALPHA.indexOf(c[i]!) * latRes;
    lng += ALPHA.indexOf(c[i + 1] ?? '2') * lngRes;
  }
  for (let i = 10; i < c.length; i++) { // grid refinement 5 × 4
    latRes /= 5; lngRes /= 4;
    const d = ALPHA.indexOf(c[i]!);
    lat += Math.floor(d / 4) * latRes; lng += (d % 4) * lngRes;
  }
  return { lat: lat + latRes / 2, lng: lng + lngRes / 2 };
}

/** First `digits` (even, ≤ 10) characters of the plus code for a point — enough to recover a short code. */
export function encodePlusPrefix(lat: number, lng: number, digits: number): string {
  let la = Math.min(Math.max(lat, -90), 89.9999999) + 90, ln = (((lng + 180) % 360) + 360) % 360;
  let out = '';
  for (let i = 0; i < digits / 2; i++) {
    const r = PAIR_RES[i]!;
    const a = Math.floor(la / r), b = Math.floor(ln / r);
    out += ALPHA[a]! + ALPHA[b]!;
    la -= a * r; ln -= b * r;
  }
  return out;
}

export function recoverPlusCode(short: string, near: LatLng): LatLng | null {
  const s = short.toUpperCase();
  const plus = s.indexOf('+');
  if (plus < 0) return null;
  if (plus >= 8) return decodePlusCode(s);
  const pad = 8 - plus;
  if (pad % 2 !== 0 || pad > 6) return null;
  const res = Math.pow(20, 2 - pad / 2);
  const half = res / 2;
  const ref = { lat: Math.floor(near.lat / res) * res, lng: Math.floor(near.lng / res) * res };
  const p = decodePlusCode(encodePlusPrefix(ref.lat + half / 2, ref.lng + half / 2, pad) + s);
  if (!p) return null;
  if (near.lat + half < p.lat && p.lat - res >= -90) p.lat -= res; else if (near.lat - half > p.lat && p.lat + res <= 90) p.lat += res;
  if (near.lng + half < p.lng) p.lng -= res; else if (near.lng - half > p.lng) p.lng += res;
  return p;
}

// ------------------------------------------------------------------ the parser
export const ADDIS: LatLng = { lat: 9.0192, lng: 38.7525 };

export function parseMapInput(raw: string, near: LatLng = ADDIS): Parsed | null {
  const text = raw.trim();
  if (!text) return null;

  // geo: URI
  const geo = text.match(/geo:(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/i);
  if (geo && ok(Number(geo[1]), Number(geo[2]))) return { lat: Number(geo[1]), lng: Number(geo[2]), source: 'GEO_URI' };

  // URLs
  const urlMatch = text.match(/https?:\/\/\S+/i);
  if (urlMatch) {
    let u: URL | null = null;
    try { u = new URL(urlMatch[0]); } catch { u = null; }
    if (u) {
      const host = u.hostname.toLowerCase();
      const full = decodeURIComponent(u.href);
      const src: Parsed['source'] = /google|goo\.gl/.test(host) ? 'GOOGLE' : /apple/.test(host) ? 'APPLE' : /openstreetmap|osm\.org/.test(host) ? 'OSM' : /waze/.test(host) ? 'WAZE' : 'MAP_LINK';
      // Google's exact pin (!3d…!4d…) beats the viewport centre (@…)
      const d34 = full.match(/!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/);
      if (d34 && ok(Number(d34[1]), Number(d34[2]))) return { lat: Number(d34[1]), lng: Number(d34[2]), source: src };
      const ml = u.searchParams.get('mlat'), mo = u.searchParams.get('mlon');
      if (ml && mo && ok(Number(ml), Number(mo))) return { lat: Number(ml), lng: Number(mo), source: src };
      for (const k of ['q', 'query', 'll', 'destination', 'daddr', 'sll', 'center', 'saddr']) {
        const p = pair(u.searchParams.get(k));
        if (p) return { ...p, source: src };
      }
      const path = full.match(/\/(?:place|search|dir)\/+(-?\d{1,2}\.\d+)\s*,\s*\+?\s*(-?\d{1,3}\.\d+)/);
      if (path && ok(Number(path[1]), Number(path[2]))) return { lat: Number(path[1]), lng: Number(path[2]), source: src };
      const at = full.match(/@(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)/);
      if (at && ok(Number(at[1]), Number(at[2]))) return { lat: Number(at[1]), lng: Number(at[2]), source: src };
      const hash = u.hash.match(/map=\d+\/(-?\d+(?:\.\d+)?)\/(-?\d+(?:\.\d+)?)/);
      if (hash && ok(Number(hash[1]), Number(hash[2]))) return { lat: Number(hash[1]), lng: Number(hash[2]), source: src };
      const pc = full.match(/\b([23456789CFGHJMPQRVWX]{4,8}\+[23456789CFGHJMPQRVWX]{2,7})/i);
      if (pc) { const p = recoverPlusCode(pc[1]!, near); if (p) return { ...p, source: 'PLUS_CODE' }; }
      return null; // a link without coordinates (short link or place id) → needsResolve / ask for the pin
    }
  }

  // plus code in free text ("7W2H+5C Addis Ababa")
  const pc = text.match(/\b([23456789CFGHJMPQRVWX]{2,8}\+[23456789CFGHJMPQRVWX]{0,7})/i);
  if (pc) { const p = recoverPlusCode(pc[1]!, near); if (p && ok(p.lat, p.lng)) return { ...p, source: 'PLUS_CODE' }; }

  // DMS: 8°59'42.3"N 38°45'14.2"E
  const dms = text.match(/(\d{1,2})[°\s]+(\d{1,2})['′\s]+(\d{1,2}(?:\.\d+)?)["″]?\s*([NS])[\s,]+(\d{1,3})[°\s]+(\d{1,2})['′\s]+(\d{1,2}(?:\.\d+)?)["″]?\s*([EW])/i);
  if (dms) {
    const v = (d: string, m: string, s: string, h: string) => (Number(d) + Number(m) / 60 + Number(s) / 3600) * (/[SW]/i.test(h) ? -1 : 1);
    const lat = v(dms[1]!, dms[2]!, dms[3]!, dms[4]!), lng = v(dms[5]!, dms[6]!, dms[7]!, dms[8]!);
    if (ok(lat, lng)) return { lat: Number(lat.toFixed(6)), lng: Number(lng.toFixed(6)), source: 'DMS' };
  }

  // plain decimal pair
  const m = text.match(/(-?\d{1,2}\.\d{3,})\s*[,;\s]\s*(-?\d{1,3}\.\d{3,})/);
  if (m && ok(Number(m[1]), Number(m[2]))) return { lat: Number(m[1]), lng: Number(m[2]), source: 'COORDINATES' };
  return null;
}

/** Short links that only reveal coordinates after following their redirect. */
export const SHORT_LINK_HOSTS = ['maps.app.goo.gl', 'goo.gl', 'g.co', 'maps.google.com', 'www.google.com', 'google.com', 'maps.apple.com', 'waze.com', 'www.waze.com'];
export function needsResolve(raw: string): string | null {
  const m = raw.trim().match(/https:\/\/\S+/i);
  if (!m) return null;
  try {
    const u = new URL(m[0]);
    return SHORT_LINK_HOSTS.includes(u.hostname.toLowerCase()) && !parseMapInput(m[0]) ? u.href : null;
  } catch { return null; }
}

/** Rough box around Ethiopia — outside it we warn, we do not refuse. */
export const inEthiopia = (p: LatLng) => p.lat >= 3.3 && p.lat <= 15 && p.lng >= 32.9 && p.lng <= 48.1;
