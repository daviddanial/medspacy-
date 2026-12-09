import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { requireAnyPermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { AppError } from '../../lib/errors.js';
import { ADDIS, inEthiopia, needsResolve, parseMapInput, SHORT_LINK_HOSTS } from './map-link.js';
import { roadRoute } from './route.js';

/**
 * Fix 08 (C) — GET /geo/resolve?text=…&lat=&lng=  → { lat, lng, source, resolvedUrl?, outsideEthiopia }
 * Pasted text is parsed directly; a short Google/Apple link is followed (redirects only, HTTPS, the
 * allow-listed map hosts only — never an arbitrary URL, so this cannot be used to reach internal hosts).
 */
export const resolveRouter = Router();
resolveRouter.use(requireAnyPermission(P.APPOINTMENTS_WRITE, P.JOBS_WRITE, P.JOBS_COMPLETE_SUBMIT), rateLimit({ windowMs: 60_000, limit: 30 }));

type Fetch = (url: string, init: { redirect: 'manual'; signal: AbortSignal; method: string; headers: Record<string, string> }) => Promise<{ status: number; headers: { get(n: string): string | null } }>;
let fetchImpl: Fetch = fetch as unknown as Fetch;
export const setResolveFetch = (f: Fetch) => { fetchImpl = f; };

export async function followShortLink(url: string): Promise<string> {
  let current = url;
  for (let hop = 0; hop < 5; hop++) {
    const u = new URL(current);
    const allowed = u.protocol === 'https:' && SHORT_LINK_HOSTS.includes(u.hostname.toLowerCase());
    if (!allowed) {
      // every hop must stay on the map hosts — a redirect elsewhere is never fetched
      if (hop === 0) throw new AppError(422, 'LINK_NOT_ALLOWED', 'Only Google, Apple or Waze map links can be opened');
      return current;
    }
    const r = await fetchImpl(current, { redirect: 'manual', method: 'GET', signal: AbortSignal.timeout(5000), headers: { 'User-Agent': 'Mozilla/5.0 (map-link-resolver)' } });
    const loc = r.headers.get('location');
    if (r.status >= 300 && r.status < 400 && loc) {
      current = new URL(loc, current).href;
      if (parseMapInput(current)) return current;
      continue;
    }
    return current;
  }
  return current;
}

resolveRouter.get('/resolve', validate({ query: z.object({ text: z.string().trim().min(3).max(2000), lat: z.coerce.number().optional(), lng: z.coerce.number().optional() }) }), async (req, res, next) => {
  try {
    const q = req.query as unknown as { text: string; lat?: number; lng?: number };
    const near = q.lat != null && q.lng != null ? { lat: q.lat, lng: q.lng } : ADDIS;
    let parsed = parseMapInput(q.text, near);
    let resolvedUrl: string | undefined;
    if (!parsed) {
      const short = needsResolve(q.text);
      if (short) {
        resolvedUrl = await followShortLink(short);
        parsed = parseMapInput(resolvedUrl, near);
      }
    }
    if (!parsed) throw new AppError(422, 'NO_COORDINATES', 'No location found in that text. In Google Maps, drop a pin and share it, or paste the coordinates (e.g. 8.995, 38.754).');
    res.json({ lat: Number(parsed.lat.toFixed(6)), lng: Number(parsed.lng.toFixed(6)), source: parsed.source, resolvedUrl, outsideEthiopia: !inEthiopia(parsed) });
  } catch (e) { next(e); }
});

/**
 * Fix 10 — GET /geo/route?points=lat,lng;lat,lng[;lat,lng]  (2–4 points: truck → stop 1 → stop 2)
 * → { distanceM, durationS, polyline: [[lat,lng]…], source: OSRM | STRAIGHT }
 */
const Pt = /^-?\d{1,2}(\.\d+)?,-?\d{1,3}(\.\d+)?$/;
resolveRouter.get('/route', validate({ query: z.object({ points: z.string().max(200) }) }), async (req, res, next) => {
  try {
    const parts = String((req.query as { points: string }).points).split(';');
    if (parts.length < 2 || parts.length > 4 || !parts.every((p) => Pt.test(p))) throw new AppError(422, 'BAD_POINTS', 'Send 2 to 4 points as lat,lng;lat,lng');
    const pts = parts.map((p) => { const [lat, lng] = p.split(',').map(Number) as [number, number]; return { lat, lng }; });
    if (pts.some((p) => Math.abs(p.lat) > 90 || Math.abs(p.lng) > 180)) throw new AppError(422, 'BAD_POINTS', 'Coordinates out of range');
    res.setHeader('Cache-Control', 'private, max-age=60');
    res.json(await roadRoute(pts));
  } catch (e) { next(e); }
});
