/**
 * Map pins. Every pickup / destination needs BOTH a free-text address (landmarks matter in
 * Ethiopia) AND a map pin chosen on the map, from search, or from the device GPS.
 */
import { z } from 'zod';
import { distanceM } from './geo.js';

/** Bounding box of the service country. Default: Ethiopia (with a small margin). Configurable per company. */
export interface CountryBox { minLat: number; maxLat: number; minLng: number; maxLng: number }
export const ETHIOPIA_BOX: CountryBox = { minLat: 3.3, maxLat: 15.0, minLng: 32.9, maxLng: 48.1 };

export const PinSource = z.enum(['MAP_PIN', 'SEARCH_RESULT', 'DEVICE_GPS']);

export const PinnedLocationInput = z.object({
  addressText: z.string().trim().min(3, 'Write the address / landmark').max(500),
  landmark: z.string().max(200).optional(),
  subCity: z.string().max(80).optional(),
  woreda: z.string().max(40).optional(),
  city: z.string().max(80).default('Addis Ababa'),
  floor: z.number().int().min(0).max(60).optional(),
  hasElevator: z.boolean().default(false),
  latitude: z.number().min(-90).max(90),
  longitude: z.number().min(-180).max(180),
  pinSource: PinSource,
  pinAccuracyM: z.number().min(0).max(10_000).optional(),
});
export type PinnedLocationInput = z.infer<typeof PinnedLocationInput>;

/** Returns problems (empty = OK). 0,0 and out-of-country pins are almost always mistakes. */
export function pinProblems(lat: number, lng: number, box: CountryBox = ETHIOPIA_BOX): string[] {
  const p: string[] = [];
  if (Math.abs(lat) < 0.001 && Math.abs(lng) < 0.001) p.push('PIN_AT_ZERO');
  if (lat < box.minLat || lat > box.maxLat || lng < box.minLng || lng > box.maxLng) p.push('PIN_OUTSIDE_COUNTRY');
  return p;
}

/** Pickup and destination pinned on the same spot is usually a dispatcher mistake (warn, don't block). */
export const samePlaceWarning = (a: { latitude: number; longitude: number }, b: { latitude: number; longitude: number }) =>
  distanceM(a.latitude, a.longitude, b.latitude, b.longitude) < 50;
