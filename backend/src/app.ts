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
import { reportsRouter } from './modules/reports/reports.routes.js';
import { gpsRouter, gpsProviderRouter } from './modules/gps/gps.routes.js';
import { syncRouter } from './modules/sync/sync.routes.js';
import { paymentsRouter } from './modules/payments/payments.routes.js';
import { expensesRouter } from './modules/expenses/expenses.routes.js';
import { customersRouter } from './modules/customers/customers.routes.js';
import { registerProvider } from './modules/gps/providers/provider.js';
import { genericHttpAdapter } from './modules/gps/providers/generic-http.adapter.js';
import { adminDashboard } from './modules/dashboard/admin-dashboard.service.js';
import { buildDashboard } from './modules/dashboard/dashboard.service.js';
import { completionRouter } from './modules/completion/completion.routes.js';
import { locationsRouter } from './modules/locations/locations.routes.js';
import { geoRouter } from './modules/geo/geo.routes.js';
import { ledgerRouter } from './modules/ledger/ledger.routes.js';
import { usersRouter } from './modules/users/users.routes.js';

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

  const v1 = express.Router();
  v1.use('/auth', authRouter);
  v1.use('/gps/providers', gpsProviderRouter); // HMAC-authenticated machine endpoint

  v1.use(authenticate, idempotency);
  v1.get('/dashboard', requirePermission(P.DASHBOARD_OPS), async (req, res, next) => { try { res.json(await buildDashboard(req.user!)); } catch (e) { next(e); } });
  v1.get('/dashboard/admin', requirePermission(P.DASHBOARD_FINANCE), async (_req, res, next) => { try { res.json(await adminDashboard()); } catch (e) { next(e); } });
  v1.use('/', completionRouter);
  v1.use('/locations', locationsRouter);
  v1.use('/geo', geoRouter);
  v1.use('/ledger', ledgerRouter);
  v1.use('/users', usersRouter);
  v1.use('/customers', customersRouter);
  v1.use('/appointments', appointmentsRouter);
  v1.use('/payments', paymentsRouter);
  v1.use('/expenses', expensesRouter);
  v1.use('/jobs', jobsRouter);
  v1.use('/reports', reportsRouter);
  v1.use('/gps', gpsRouter);
  v1.use('/sync', syncRouter);
  // + quotes, salaries, vehicles, employees, materials, notifications, settings, users (same pattern)
  app.use('/api/v1', v1);

  app.use(errorHandler);
  return app;
}
