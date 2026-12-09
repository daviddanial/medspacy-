/** Fix 12 — the web app (iPhone / any browser) is served by the API server at /app/. */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import express from 'express';
import { createApp } from '../../src/app.js';
import { mountWebApp, webAppCsp } from '../../src/modules/web-app/web-app.js';

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'webapp-'));
fs.writeFileSync(path.join(dir, 'index.html'), '<!DOCTYPE html><html><head><base href="/app/"></head><body>app</body></html>');
fs.writeFileSync(path.join(dir, 'main.dart.js'), 'console.log(1)');
fs.writeFileSync(path.join(dir, 'sqlite3.wasm'), Buffer.from([0, 0x61, 0x73, 0x6d, 1, 0, 0, 0]));
afterAll(() => fs.rmSync(dir, { recursive: true, force: true }));

describe('Fix 12 — web app', () => {
  it('without WEB_APP_DIR nothing changes: /app is not served', async () => {
    const before = process.env.WEB_APP_DIR;
    delete process.env.WEB_APP_DIR;
    const app = createApp();
    expect((await request(app).get('/app/')).status).toBe(404);
    expect((await request(app).get('/')).status).toBe(404);
    if (before !== undefined) process.env.WEB_APP_DIR = before;
  });

  it('a folder without index.html (build not run yet) is not served', () => {
    const empty = fs.mkdtempSync(path.join(os.tmpdir(), 'webapp-empty-'));
    expect(mountWebApp(express(), empty)).toBe(false);
    fs.rmSync(empty, { recursive: true });
  });

  describe('with WEB_APP_DIR', () => {
    process.env.WEB_APP_DIR = dir;
    const app = createApp();
    delete process.env.WEB_APP_DIR;

    it('the server address opens the app', async () => {
      const r = await request(app).get('/');
      expect(r.status).toBe(302);
      expect(r.headers.location).toBe('/app/');
      const r2 = await request(app).get('/app');
      expect(r2.status).toBe(301);
      expect(r2.headers.location).toBe('/app/');
    });

    it('/app/ is the page, with its own Content-Security-Policy, GPS + camera allowed, always revalidated', async () => {
      const r = await request(app).get('/app/');
      expect(r.status).toBe(200);
      expect(r.text).toContain('<base href="/app/">');
      const csp = r.headers['content-security-policy'];
      expect(csp).toContain("script-src 'self' 'wasm-unsafe-eval'");
      expect(csp).not.toContain("'unsafe-eval'"); // only WebAssembly, never JS eval
      expect(csp).toContain('https://tile.openstreetmap.org');
      expect(csp).toContain("frame-ancestors 'none'");
      expect(r.headers['permissions-policy']).toBe('geolocation=(self), camera=(self), microphone=()');
      expect(r.headers['cache-control']).toBe('no-cache');
      expect(r.headers['strict-transport-security']).toBeDefined(); // helmet still applies
    });

    it('the offline-queue database engine is served as WebAssembly', async () => {
      const r = await request(app).get('/app/sqlite3.wasm');
      expect(r.status).toBe(200);
      expect(r.headers['content-type']).toBe('application/wasm');
      expect((await request(app).get('/app/main.dart.js')).headers['content-type']).toMatch(/javascript/);
    });

    it('the API itself keeps its own strict policy (not the web app\'s)', async () => {
      const r = await request(app).get('/api/v1/nothing-here');
      expect(r.headers['content-security-policy'] ?? '').not.toContain('wasm-unsafe-eval');
      expect(r.headers['permissions-policy']).toBeUndefined();
    });

    it('no path tricks out of the folder', async () => {
      expect((await request(app).get('/app/..%2f..%2fetc%2fpasswd')).status).toBe(404);
      expect((await request(app).get('/app/../package.json')).status).toBe(404);
    });
  });

  it('another map tile server, or a whole custom policy, can be configured', () => {
    expect(webAppCsp({ MAP_TILE_ORIGIN: 'https://a.tiles.example https://b.tiles.example' })).toContain('img-src \'self\' data: blob: https://a.tiles.example https://b.tiles.example');
    expect(webAppCsp({ WEB_APP_CSP: "default-src 'self'" })).toBe("default-src 'self'");
  });
});
