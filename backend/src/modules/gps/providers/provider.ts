import type { Request } from 'express';

/** Normalised fix produced by any provider (HTTP webhook, MQTT, TCP gateway, polling API). */
export interface NormalizedFix {
  externalDeviceId: string; // IMEI / provider id -> gps_devices(provider, external_id)
  latitude: number;
  longitude: number;
  recordedAt: Date;
  speedKmh?: number;
  heading?: number;
  accuracyM?: number;
  altitudeM?: number;
  ignitionOn?: boolean;
  batteryPct?: number;
  raw?: unknown;
}

/**
 * Adapter contract. Do NOT assume a manufacturer. Adapters:
 *  - HTTP/webhook:  implement verify() + parse(); mounted at POST /api/v1/gps/providers/:provider/webhook
 *  - Polling API:   implement poll(); scheduled by jobs/scheduler.ts
 *  - MQTT:          a small subscriber process calls ingestDeviceFixes(provider, parse(message))
 *  - TCP protocols: run a dedicated gateway (e.g. Traccar server) and integrate via its HTTP forwarder/API,
 *                   instead of writing binary protocol parsers inside the API process.
 */
export interface GpsProviderAdapter {
  readonly id: string;
  verify?(req: Request): boolean;
  parse(payload: unknown): NormalizedFix[];
  poll?(since: Date, credentials: Record<string, string>): Promise<NormalizedFix[]>;
}

const registry = new Map<string, GpsProviderAdapter>();
export const registerProvider = (a: GpsProviderAdapter) => registry.set(a.id, a);
export const getProvider = (id: string) => registry.get(id);
