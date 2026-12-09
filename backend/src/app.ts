import path from 'node:path';
import { createRequire } from 'node:module';
import express from 'express';
import helmet from 'helmet';
import cors from 'cors';
import compression from 'compression';
import rateLimit from 'express-rate-limit';
import { pinoHttp } from 'pino-http';
import { randomUUID } from 'node:crypto';
import { env } from './config/env.js';
import { logger } from './lib/logger.js';
import { prisma } from './lib/prisma.js';
import { authenticate } from './middleware/auth.js';
import { idempotency } from './middleware/idempotency.js';
import { errorHandler } from './middleware/error-handler.js';
import { requirePermission } from './middleware/rbac.js';
import { P } from './middleware/permissions.js';
import { authRouter } from './modules/auth/auth.routes.js';
import { jobsRouter } from './modules/jobs/jobs.routes.js';
import { appointmentsRouter } from './modules/appointments/appointments.routes.js';
import { driverOffersRouter } from './modules/driver-offers/driver-offers.js';
import { reportsRouter } from './modules/reports/reports.routes.js';
import { gpsRouter, gpsProviderRouter, gpsTrackRouter } from './modules/gps/gps.routes.js';
import { syncRouter } from './modules/sync/sync.routes.js';
import { paymentsRouter } from './modules/payments/payments.routes.js';
import { expensesRouter } from './modules/expenses/expenses.routes.js';
import { customersRouter } from './modules/customers/customers.routes.js';
import { registerProvider } from './modules/gps/providers/provider.js';
import { genericHttpAdapter } from './modules/gps/providers/generic-http.adapter.js';
import { buildDashboard } from './modules/dashboard/dashboard.service.js';
import { completionRouter } from './modules/completion/completion.routes.js';
import { locationsRouter } from './modules/locations/locations.routes.js';
import { geoRouter } from './modules/geo/geo.routes.js';
import { availabilityRouter } from './modules/availability/availability.routes.js';
import { ledgerRouter } from './modules/ledger/ledger.routes.js';
import { ledgerFormsRouter } from './modules/ledger/ledger-forms.routes.js';
import { receiptsRouter } from './modules/receipts/receipts.routes.js';
import { resolveRouter } from './modules/geo/resolve.routes.js';
import { liveShareRouter, livePage, publicLiveRouter } from './modules/live-share/live-share.routes.js';
import { autoCloseRouter } from './modules/jobs/auto-close.routes.js';
import { metaRouter } from './modules/meta/meta.routes.js';
import { taskLogsRouter } from './modules/task-logs/task-logs.routes.js';
import { mountWebApp } from './modules/web-app/web-app.js';

registerProvider(genericHttpAdapter);

export function createApp() {
  const app = express();
  app.set('trust proxy', 1); // behind NGINX
  app.disable('x-powered-by');
  app.use((req, res, next) => { req.requestId = req.header('X-Request-Id') ?? randomUUID(); res.setHeader('X-Request-Id', req.requestId); next(); });
  app.use(pinoHttp({ logger, genReqId: (req: express.Request) => req.requestId! }));
  app.use(helmet());
  app.use(cors({ origin: env.CORS_ORIGINS.split(',').filter(Boolean), credentials: false }));
  app.use(compression());
  // Keep raw body for webhook signature verification.
  app.use(express.json({ limit: '2mb', verify: (req, _res, buf) => { (req as express.Request & { rawBody?: Buffer }).rawBody = buf; } }));
  app.use('/api/', rateLimit({ windowMs: 60_000, limit: 300, standardHeaders: true, legacyHeaders: false }));

  // Health checks (no auth): liveness = process up, readiness = DB reachable.
  app.get('/health/live', (_req, res) => res.json({ status: 'ok' }));
  app.get('/health/ready', async (_req, res) => {
    try { await prisma.$queryRaw`SELECT 1`; res.json({ status: 'ready', time: new Date().toISOString() }); }
    catch { res.status(503).json({ status: 'db_unavailable' }); }
  });

  // Fix 12: the web app (iPhone / any browser) at /app/, served by this same server.
  mountWebApp(app);

  // Fix 08: the map library for the live-location page is served by THIS server (no CDN: works where
  // public CDNs are slow or blocked). Versioned by package.json; cached for a day.
  app.use('/static/leaflet', express.static(path.join(path.dirname(createRequire(import.meta.url).resolve('leaflet/package.json')), 'dist'), { maxAge: '1d', index: false }));
  // Fix 08: the page a shared live-location link opens (no login; the token is the permission)
  app.get('/t/:token', rateLimit({ windowMs: 60_000, limit: 30 }), (req, res) => {
    const t = req.params.token ?? '';
    if (!/^[A-Za-z0-9_-]{40,60}$/.test(t)) return res.status(404).type('text').send('Not found');
    livePage(res, t);
  });

  const v1 = express.Router();
  v1.use('/auth', authRouter);
  v1.use('/', metaRouter); // Fix 05: GET /api/v1/meta (no auth) — server version + features
  v1.use('/gps/providers', gpsProviderRouter); // HMAC-authenticated machine endpoint
  v1.use('/gps/track', gpsTrackRouter); // Fix 11: phone points with the GPS session's own token (works while logged out)
  v1.use('/public', publicLiveRouter); // Fix 08: live-location JSON for shared links (token = permission)

  v1.use(authenticate, idempotency);
  // Fix 01: one role-aware dashboard. Finance block only for dashboard.finance.read (ADMIN by default).
  v1.get('/dashboard', requirePermission(P.DASHBOARD_OPS), async (req, res, next) => { try { res.json(await buildDashboard(req.user!)); } catch (e) { next(e); } });
  v1.use('/', completionRouter); // /jobs/:id/completion, /jobs/:id/completion/confirm|reject, /completions/pending
  v1.use('/locations', locationsRouter);
  v1.use('/geo', resolveRouter); // Fix 08: paste a map link / coordinates / plus code
  v1.use('/geo', geoRouter);
  v1.use('/gps/live-shares', liveShareRouter); // Fix 08: Telegram-style live location links
  v1.use('/auto-close', autoCloseRouter); // Fix 08: past days closed automatically
  v1.use('/availability', availabilityRouter); // Fix 03: vehicle × morning/afternoon booking calendar
  v1.use('/ledger', ledgerRouter); // Fix 05: server side of the Ledger screen
  v1.use('/ledger', ledgerFormsRouter); // Fix 07: + Income / + Expense forms (options, payment targets, salary)
  v1.use('/receipts', receiptsRouter); // Fix 07: receipt photos / bank screenshots
  v1.use('/', taskLogsRouter); // Fix 05: optional crew task times
  v1.use('/customers', customersRouter);
  v1.use('/appointments', appointmentsRouter);
  v1.use('/driver/offers', driverOffersRouter); // Fix 13/14: bookings offered to drivers on their day
  v1.use('/payments', paymentsRouter);
  v1.use('/expenses', expensesRouter);
  v1.use('/jobs', jobsRouter);
  v1.use('/reports', reportsRouter);
  v1.use('/gps', gpsRouter);
  v1.use('/sync', syncRouter);
  // + quotes, salaries, vehicles, employees, materials, notifications, settings, users (same pattern)
  // Fix 05: unknown API paths answer JSON (not Express's HTML page), so an app talking to an older
  // or newer server can say "the server needs the update" instead of showing a raw exception.
  v1.use((req, res) => { res.status(404).json({ error: { code: 'ROUTE_NOT_FOUND', message: `No API endpoint ${req.method} ${req.path}`, requestId: req.requestId } }); });
  app.use('/api/v1', v1);

  app.use(errorHandler);
  return app;
}
