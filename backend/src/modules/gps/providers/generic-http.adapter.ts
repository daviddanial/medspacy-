import { createHmac, timingSafeEqual } from 'node:crypto';
import type { Request } from 'express';
import { z } from 'zod';
import { env } from '../../../config/env.js';
import type { GpsProviderAdapter, NormalizedFix } from './provider.js';

/**
 * Generic JSON webhook:
 *   POST /api/v1/gps/providers/generic-http/webhook
 *   X-Signature: hex(HMAC_SHA256(rawBody, GPS_WEBHOOK_SECRET_GENERIC))
 *   { "fixes": [{ "deviceId": "867...", "lat": 9.01, "lng": 38.76, "ts": "2026-11-18T07:00:00Z", "speed": 32 }] }
 */
const Body = z.object({
  fixes: z.array(z.object({
    deviceId: z.string().min(1), lat: z.number().min(-90).max(90), lng: z.number().min(-180).max(180),
    ts: z.string().datetime(), speed: z.number().min(0).max(300).optional(), heading: z.number().min(0).max(360).optional(),
    accuracy: z.number().min(0).optional(), altitude: z.number().optional(), ignition: z.boolean().optional(), battery: z.number().int().min(0).max(100).optional(),
  })).max(1000),
});

export const genericHttpAdapter: GpsProviderAdapter = {
  id: 'generic-http',
  verify(req: Request & { rawBody?: Buffer }) {
    const secret = env.GPS_WEBHOOK_SECRET_GENERIC;
    const sig = req.header('X-Signature');
    if (!secret || !sig || !req.rawBody) return false;
    const expected = createHmac('sha256', secret).update(req.rawBody).digest();
    const given = Buffer.from(sig, 'hex');
    return given.length === expected.length && timingSafeEqual(given, expected);
  },
  parse(payload: unknown): NormalizedFix[] {
    return Body.parse(payload).fixes.map((f) => ({
      externalDeviceId: f.deviceId, latitude: f.lat, longitude: f.lng, recordedAt: new Date(f.ts),
      speedKmh: f.speed, heading: f.heading, accuracyM: f.accuracy, altitudeM: f.altitude, ignitionOn: f.ignition, batteryPct: f.battery, raw: f,
    }));
  },
};
