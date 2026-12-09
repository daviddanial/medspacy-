import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { requireAnyPermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { AppError } from '../../lib/errors.js';
import { NominatimGeocoder, type Geocoder } from './geocoder.js';

// Fix 08: ON by default (v1.7 left it off unless GEOCODER_URL was set → "search doesn't work").
// Default = the public OpenStreetMap Nominatim (free; max 1 request/second, cached here 24 h, needs a
// real contact in GEOCODER_USER_AGENT). Set GEOCODER_URL to your own instance, or GEOCODER_DISABLED=true.
let geocoder: Geocoder | null = process.env.GEOCODER_DISABLED === 'true' || process.env.NODE_ENV === 'test'
  ? null
  : new NominatimGeocoder({ baseUrl: process.env.GEOCODER_URL ?? 'https://nominatim.openstreetmap.org', userAgent: process.env.GEOCODER_USER_AGENT ?? 'logistics-ops-server', countryCodes: process.env.GEOCODER_COUNTRIES ?? 'et' });
export const setGeocoder = (g: Geocoder | null) => { geocoder = g; }; // tests / other providers

export const geoRouter = Router();
geoRouter.use(requireAnyPermission(P.APPOINTMENTS_WRITE, P.JOBS_WRITE, P.JOBS_COMPLETE_SUBMIT), rateLimit({ windowMs: 60_000, limit: 60 }));

const need = () => { if (!geocoder) throw new AppError(503, 'GEOCODER_DISABLED', 'Address search is not configured — drop the pin on the map'); return geocoder; };

geoRouter.get('/search', validate({ query: z.object({ q: z.string().min(3).max(200), lat: z.coerce.number().optional(), lng: z.coerce.number().optional() }) }), async (req, res, next) => {
  try {
    const q = req.query as unknown as { q: string; lat?: number; lng?: number };
    res.json(await need().search(q.q, q.lat != null && q.lng != null ? { lat: q.lat, lng: q.lng } : undefined));
  } catch (e) { next(e); }
});

geoRouter.get('/reverse', validate({ query: z.object({ lat: z.coerce.number().min(-90).max(90), lng: z.coerce.number().min(-180).max(180) }) }), async (req, res, next) => {
  try {
    const q = req.query as unknown as { lat: number; lng: number };
    res.json(await need().reverse(q.lat, q.lng));
  } catch (e) { next(e); }
});
