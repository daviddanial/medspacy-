# Moving Ops

Moving and packing operations app — Flutter client for Android and the browser, Node/TypeScript API and PostgreSQL.

## Current version

- **v1.18.0+19** — Android APK and installable web app
- API: Node 22 / TypeScript / Express / Prisma / PostgreSQL 16
- Android package: `com.feyadigital.moving_ops`

## Features

- Appointment registration with pickup and destination **map pins**; address fills from the placed pin
- Booking calendar by truck and morning/afternoon slot
- Bookings sent to all drivers on the day; the first driver to accept takes it
- Driver job acceptance, field status flow and **Finish job with GPS evidence**
- Office edit/delete of bookings, with a required reason for deletion
- Dispatcher completion review with verification method
- Role-based dashboard; finance visible only to roles with `dashboard.finance.read`
- **Ledger** with Income/Expense tabs, receipt photos, payment reversal and expense void
- **Reports** with category/subcategory breakdown, 12-month trend and advances on unfinalized moves
- Live truck map, live-location links and per-job GPS sharing after logout
- Offline outbox for field status, expenses, task times and completion submissions
- **Web app** served by the API at `/app/`; installable from Safari with **Add to Home Screen**
- Motion and feedback: slide-to-confirm driver actions, loading skeletons, one confirmation dialog and colour-coded success/error messages

## Layout

- `app/` — Flutter app (Android and web)
- `backend/` — Express API, Prisma schema/migrations, seed, tests
- `deploy/` — Docker Compose, environment template and web-app output folder

## Backend setup

```bash
cd backend
npm ci
cp .env.example .env
# edit DATABASE_URL and every secret
npx prisma generate
npx prisma migrate deploy
npm run seed
npm run dev
```

First admin:

```bash
npm run create-admin
```

Tests:

```bash
npx tsc --noEmit
npm test
```

## Android build

The API URL is compiled in at build time.

```bash
cd app
flutter pub get
flutter gen-l10n
flutter build apk --release \
  --target-platform android-arm64 \
  --dart-define=API_BASE_URL=https://your-api.example.com \
  --dart-define=ENV=prod \
  --obfuscate --split-debug-info=build/symbols
```

## Web build

```bash
cd app
bash scripts/build-web.sh bet ../deploy/web-app/current
```

The API serves that folder at `/app/` when `WEB_APP_DIR` points to `current/`.
See `WEB_APP.md` for the iPhone installation steps and the driver GPS limitation.

## Docker deployment

```bash
cd deploy
cp .env.example .env.production
# fill every CHANGE_ME value; generate secrets with openssl
mkdir -p web-app/current
docker compose --env-file .env.production up -d --build
```

Caddy or nginx should forward the API domain to `127.0.0.1:8081` (or to the
`api` container on a shared Docker network). The API itself serves `/api/…`,
`/health/…`, `/t/…` and `/app/…`.

## Security notes

- No production secrets, `.env` files, keystores or APK signing keys are committed.
- `POSTGRES_PASSWORD` and JWT/data-encryption secrets come from `deploy/.env.production`.
- Reverse/void financial entries instead of deleting them; financial records are append-only.
- Deletion of a booking requires a reason and is refused after money has been received.

## iOS

The iOS project is included under `app/ios/`. Building an IPA requires macOS and Xcode (or a cloud Mac build); see `IOS_BUILD.md`.
