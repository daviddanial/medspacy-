/** Haversine distance in metres. */
export function distanceM(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const R = 6_371_000;
  const toRad = (d: number) => (d * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(a));
}

export type SignalState = 'LIVE' | 'STALE' | 'OFFLINE' | 'NO_FIX';

/**
 * NEVER present an old location as live. Thresholds come from settings:
 *   age <= liveSec          -> LIVE
 *   liveSec < age <= offSec -> STALE   (show "last seen X min ago", grey marker)
 *   age > offSec / none     -> OFFLINE (show last known position with hatched marker)
 *   reporting but accuracy too poor -> NO_FIX
 */
export function signalState(lastFixAt: Date | null, now: Date, liveSec: number, offlineSec: number, lastAccuracyM?: number | null, maxAccuracyM = 100): SignalState {
  if (!lastFixAt) return 'OFFLINE';
  const age = (now.getTime() - lastFixAt.getTime()) / 1000;
  if (age > offlineSec) return 'OFFLINE';
  if (age > liveSec) return 'STALE';
  if (lastAccuracyM != null && lastAccuracyM > maxAccuracyM) return 'NO_FIX';
  return 'LIVE';
}

/** Choose between phone and device fixes: the freshest VALID one wins; ties prefer the device. */
export function pickBestFix<T extends { recordedAt: Date; accuracyM?: number | null; source: 'PHONE' | 'DEVICE' }>(fixes: T[], maxAccuracyM = 100): T | null {
  const valid = fixes.filter((f) => f.accuracyM == null || f.accuracyM <= maxAccuracyM);
  valid.sort((a, b) => b.recordedAt.getTime() - a.recordedAt.getTime() || (a.source === 'DEVICE' ? -1 : 1));
  return valid[0] ?? null;
}

/** Reject physically impossible jumps (GPS glitches / spoofing). */
export function isPlausibleJump(prev: { lat: number; lng: number; at: Date } | null, next: { lat: number; lng: number; at: Date }, maxKmh = 160): boolean {
  if (!prev) return true;
  const secs = Math.max(1, (next.at.getTime() - prev.at.getTime()) / 1000);
  const kmh = (distanceM(prev.lat, prev.lng, next.lat, next.lng) / secs) * 3.6;
  return kmh <= maxKmh;
}
