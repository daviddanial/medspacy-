/**
 * Address search for the map picker. The APP never calls a geocoding service directly (no keys in
 * the APK, one place to cache/throttle/switch provider). Default provider: Nominatim — use your OWN
 * Nominatim instance in production; the public osm.org instance allows max 1 request/second, needs
 * an identifying User-Agent and forbids bulk use. Google/Mapbox adapters implement the same interface.
 *
 * Ethiopian addresses are weak: search results are a starting point, the dispatcher still drops the
 * pin precisely and writes the landmark in the free-text field.
 */
export interface GeoResult { label: string; lat: number; lng: number; kind: string }
export interface Geocoder {
  search(query: string, near?: { lat: number; lng: number }): Promise<GeoResult[]>;
  reverse(lat: number, lng: number): Promise<GeoResult | null>;
}

type FetchFn = (url: string, init?: { headers?: Record<string, string> }) => Promise<{ ok: boolean; status: number; json(): Promise<unknown> }>;

export class NominatimGeocoder implements Geocoder {
  private last = 0;
  private cache = new Map<string, { at: number; value: unknown }>();

  constructor(
    private readonly opts: { baseUrl: string; userAgent: string; countryCodes?: string; minIntervalMs?: number; cacheTtlMs?: number; maxCache?: number },
    private readonly fetchFn: FetchFn = fetch as unknown as FetchFn,
    private readonly sleep = (ms: number) => new Promise((r) => setTimeout(r, ms)),
  ) {}

  private async get<T>(path: string): Promise<T> {
    const key = path;
    const hit = this.cache.get(key);
    if (hit && Date.now() - hit.at < (this.opts.cacheTtlMs ?? 24 * 3600_000)) return hit.value as T;
    const wait = (this.opts.minIntervalMs ?? 1000) - (Date.now() - this.last);
    if (wait > 0) await this.sleep(wait);
    this.last = Date.now();
    const r = await this.fetchFn(`${this.opts.baseUrl}${path}`, { headers: { 'User-Agent': this.opts.userAgent, Accept: 'application/json' } });
    if (!r.ok) throw new Error(`Geocoder HTTP ${r.status}`);
    const value = await r.json();
    if (this.cache.size >= (this.opts.maxCache ?? 2000)) this.cache.delete(this.cache.keys().next().value!);
    this.cache.set(key, { at: Date.now(), value });
    return value as T;
  }

  async search(query: string, near?: { lat: number; lng: number }): Promise<GeoResult[]> {
    const q = query.trim();
    if (q.length < 3) return [];
    const params = new URLSearchParams({ q, format: 'jsonv2', limit: '8', addressdetails: '0', 'accept-language': 'en,am' });
    if (this.opts.countryCodes) params.set('countrycodes', this.opts.countryCodes);
    if (near) {
      const d = 0.3; // ~30 km box, preferred not exclusive
      params.set('viewbox', `${near.lng - d},${near.lat + d},${near.lng + d},${near.lat - d}`);
    }
    const rows = await this.get<{ display_name: string; lat: string; lon: string; type?: string }[]>(`/search?${params}`);
    return rows.map((r) => ({ label: r.display_name, lat: Number(r.lat), lng: Number(r.lon), kind: r.type ?? 'place' }));
  }

  async reverse(lat: number, lng: number): Promise<GeoResult | null> {
    const params = new URLSearchParams({ lat: lat.toFixed(6), lon: lng.toFixed(6), format: 'jsonv2', zoom: '18', 'accept-language': 'en,am' });
    const r = await this.get<{ display_name?: string; type?: string; error?: string }>(`/reverse?${params}`);
    return r.display_name ? { label: r.display_name, lat, lng, kind: r.type ?? 'place' } : null;
  }
}
