# Moving Ops

Moving and packing operations app — Flutter Android client, Node/TypeScript API and PostgreSQL.

## Current version

- **v1.5.0+6** APK (Android arm64)
- API: Node 22 / TypeScript / Express / Prisma / PostgreSQL 16

## Features

- Appointment registration with pickup and destination **map pins**
- Dispatcher assignment and confirmation
- Driver job acceptance, field status flow and **Finish job with GPS evidence**
- Dispatcher completion review with verification method
- Role-based dashboard; finance visible to admin/accountant only
- **Ledger** with Income/Expense tabs, quick-add, payment reversal and expense void
- **Reports** with category/subcategory breakdown, 12-month trend and
  **advances on unfinalized moves**
- Account management for admin
- Offline outbox for field status and completion submissions

## Layout

- `backend/` — Express API, Prisma schema and migrations, seed, tests
- `app/` — Flutter Android app
- `deploy/` — Docker Compose and environment template

## Backend setup

```bash
cd backend
npm ci
cp .env.example .env
# edit DATABASE_URL and secrets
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
  --dart-define=ENV=prod
```

Package: `com.feyadigital.moving_ops`

## Docker deployment

```bash
cd deploy
cp .env.example .env.production
# fill every CHANGE_ME value
docker compose --env-file .env.production up -d --build
```

## Security notes

- No production secrets, `.env` files, keystores or APK signing keys are committed.
- Reverse/void financial entries instead of deleting them.
- Financial records are append-only; payments and expenses remain the single source of truth.
