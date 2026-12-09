/**
 * Fix 10 — road route for the driver's map: truck → stop 1 (pickup) → stop 2 (destination).
 * Uses an OSRM server (free, OpenStreetMap roads). Default: the public demo router — fine for a
 * few drivers, but set ROUTER_URL to your own OSRM for real traffic (its usage policy is "light use").
 * If routing is unreachable we return a straight line with an estimate, so the map always shows
 * something; the "Navigate" button hands turn-by-turn to Google Maps on the phone (no key, no cost).
 */
export interface LatLng { lat: number; lng: number }
export interface Route { distanceM: number; durationS: number; polyline: [number, number][]; source: 'OSRM' | 'STRAIGHT' }

const R = 6371000;
export function haversineM(a: LatLng, b: LatLng): number {
  const rad = (d: number) => (d * Math.PI) / 180;
  const dLat = rad(b.lat - a.lat), dLng = rad(b.lng - a.lng);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
}

/** Straight-line fallback: roads are ~1.3× longer than the crow flies; city speed ~25 km/h. */
export function straightRoute(points: LatLng[]): Route {
  let d = 0;
  for (let i = 1; i < points.length; i++) d += haversineM(points[i - 1]!, points[i]!);
  const road = d * 1.3;
  return { distanceM: Math.round(road), durationS: Math.round(road / (25_000 / 3600)), polyline: points.map((p) => [p.lat, p.lng]), source: 'STRAIGHT' };
}

type Fetch = (url: string, init: { signal: AbortSignal; headers: Record<string, string> }) => Promise<{ ok: boolean; json(): Promise<unknown> }>;
let fetchImpl: Fetch = fetch as unknown as Fetch;
export const setRouteFetch = (f: Fetch) => { fetchImpl = f; };

const cache = new Map<string, { at: number; route: Route }>();
const key = (pts: LatLng[]) => pts.map((p) => `${p.lat.toFixed(4)},${p.lng.toFixed(4)}`).join(';');

export async function roadRoute(points: LatLng[]): Promise<Route> {
  const k = key(points);
  const hit = cache.get(k);
  if (hit && Date.now() - hit.at < 10 * 60_000) return hit.route;
  const base = (process.env.ROUTER_URL ?? 'https://router.project-osrm.org').replace(/\/$/, '');
  let route: Route;
  try {
    const coords = points.map((p) => `${p.lng.toFixed(6)},${p.lat.toFixed(6)}`).join(';'); // OSRM wants lng,lat
    const r = await fetchImpl(`${base}/route/v1/driving/${coords}?overview=full&geometries=geojson`, { signal: AbortSignal.timeout(5000), headers: { 'User-Agent': process.env.GEOCODER_USER_AGENT ?? 'logistics-ops-server' } });
    if (!r.ok) throw new Error('router http');
    const j = (await r.json()) as { code?: string; routes?: { distance: number; duration: number; geometry: { coordinates: [number, number][] } }[] };
    const best = j.code === 'Ok' ? j.routes?.[0] : undefined;
    if (!best) throw new Error('no route');
    route = { distanceM: Math.round(best.distance), durationS: Math.round(best.duration), polyline: best.geometry.coordinates.map(([lng, lat]) => [lat, lng]), source: 'OSRM' };
  } catch {
    route = straightRoute(points);
  }
  if (cache.size > 500) cache.delete(cache.keys().next().value!);
  cache.set(k, { at: Date.now(), route });
  return route;
}
