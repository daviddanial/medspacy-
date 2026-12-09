# Bet Movers & Packers — iPhone web app

**Open:** https://moving-api.13.140.56.88.sslip.io/app/

The server address itself redirects to `/app/`. The web app uses the same API address it was opened from, so there is no CORS and the same HTTPS certificate is used.

## Install on iPhone

1. Open **Safari** (not Chrome).
2. Go to `https://moving-api.13.140.56.88.sslip.io/app/`.
3. Wait for the login screen.
4. Tap **Share** → **Add to Home Screen** → **Add**.
5. Open **Bet Movers** from the home screen and log in.

## Driver limitation (expected)

On iPhone, Safari cannot send GPS while the phone is locked or the app is in the background. Keep the app **open on the screen** while driving; the app asks for the screen wake lock so it does not lock by itself. If the phone is locked, the office sees “Running without GPS” until the app is opened again. Android drivers should keep using the APK, which shares in the background.

## Build / update

```bash
cd /home/hermes/workspaces/moving-ops/app
PATH=/home/hermes/flutter/bin:$PATH bash scripts/build-web.sh bet ../deploy/web-app/current
```

No API restart is needed after a web rebuild. The API serves `deploy/web-app/current` through the read-only `/srv/web-app` mount.

## Server side

- `reference/backend/src/modules/web-app/web-app.ts` mounts `/app/`, redirects `/` to `/app/`, sets its own CSP (WebAssembly, geolocation, camera, OpenStreetMap tiles) and `Cache-Control: no-cache`.
- `deploy/docker-compose.yml` sets `WEB_APP_DIR=/srv/web-app/current` and mounts `./web-app:/srv/web-app:ro`.
- Caddy already forwards all paths on `moving-api.13.140.56.88.sslip.io` to the API; no proxy change was needed.
