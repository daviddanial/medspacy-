import fs from 'node:fs';
import path from 'node:path';
import express, { type Express } from 'express';

/**
 * Fix 12 — the WEB version of the app (for iPhone and any browser), served by this server at /app/.
 *
 * Same address as the API → no CORS, the same HTTPS certificate, and the app finds the API by itself
 * (it calls the address it was opened from). Enabled only when WEB_APP_DIR points to a `flutter build web`
 * output (built with `--base-href /app/`). Otherwise /app is not served at all.
 *
 * Content-Security-Policy for the Flutter web app (replaces helmet's default for /app only):
 *  - 'wasm-unsafe-eval': CanvasKit (the Flutter renderer) and sqlite3.wasm (the offline queue) are
 *    WebAssembly; no JavaScript eval is allowed;
 *  - style 'unsafe-inline': Flutter positions its canvas with inline styles;
 *  - map tiles: the OSM tile server (or MAP_TILE_ORIGIN when the app is built with another MAP_TILE_URL);
 *  - wss: the live-truck socket on this same server.
 * WEB_APP_CSP replaces the whole policy if a device needs something else (e.g. an old iPhone).
 */
export function webAppCsp(env: NodeJS.ProcessEnv = process.env): string {
  if (env.WEB_APP_CSP) return env.WEB_APP_CSP;
  const tiles = (env.MAP_TILE_ORIGIN ?? 'https://tile.openstreetmap.org').split(/[ ,]+/).filter(Boolean).join(' ');
  return [
    "default-src 'self'",
    "script-src 'self' 'wasm-unsafe-eval'",
    "style-src 'self' 'unsafe-inline'",
    `img-src 'self' data: blob: ${tiles}`,
    `connect-src 'self' wss: ${tiles}`,
    "font-src 'self' data:",
    "worker-src 'self' blob:",
    "manifest-src 'self'",
    "object-src 'none'",
    "base-uri 'self'",
    "frame-ancestors 'none'",
  ].join('; ');
}

export function mountWebApp(app: Express, dir = process.env.WEB_APP_DIR): boolean {
  if (!dir) return false;
  const root = path.resolve(dir);
  if (!fs.existsSync(path.join(root, 'index.html'))) {
    console.warn(`WEB_APP_DIR=${root} has no index.html — the web app is NOT served (run the web build first)`);
    return false;
  }
  const csp = webAppCsp();
  // the bare server address opens the app ("/app" → "/app/" is done by express.static itself;
  // matching '/app' here would also catch '/app/' and loop)
  app.get('/', (_req, res) => res.redirect(302, '/app/'));
  app.use('/app', (_req, res, next) => {
    res.setHeader('Content-Security-Policy', csp);
    // the browser may use the GPS (driver sharing) and the camera (receipt photos) on this page only
    res.setHeader('Permissions-Policy', 'geolocation=(self), camera=(self), microphone=()');
    next();
  }, express.static(root, {
    index: 'index.html',
    // Flutter web file names are not versioned (main.dart.js…): always revalidate (ETag → 304), so
    // an update reaches every phone on the next open.
    setHeaders: (res) => res.setHeader('Cache-Control', 'no-cache'),
  }));
  return true;
}
