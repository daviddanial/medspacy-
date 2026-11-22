import { Router } from 'express';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { prisma } from '../../lib/prisma.js';
import { AppError } from '../../lib/errors.js';
import { updateStatus } from '../jobs/jobs.service.js';
import { submitCompletion } from '../completion/completion.service.js';
import { recordExpense, type RecordExpenseInput } from '../expenses/expenses.service.js';
import { ingestPhoneBatch } from '../gps/gps.service.js';
import { jobScopeWhere } from '../../middleware/rbac.js';

/**
 * Offline sync endpoint. The app's outbox sends operations IN ORDER; each has a client-generated
 * operationId (uuid) used for idempotency. Each op is applied independently and reports its own outcome,
 * so one conflict never blocks the rest of the queue.
 */
export const syncRouter = Router();

const Op = z.discriminatedUnion('type', [
  z.object({ type: z.literal('JOB_STATUS'), operationId: z.string().uuid(), jobId: z.string().uuid(), payload: z.object({ toStatus: z.string(), occurredAt: z.string().datetime(), latitude: z.number().optional(), longitude: z.number().optional(), note: z.string().optional() }) }),
  z.object({
    type: z.literal('JOB_COMPLETION'), operationId: z.string().uuid(), jobId: z.string().uuid(),
    payload: z.object({
      occurredAt: z.string().datetime(),
      pin: z.object({ lat: z.number(), lng: z.number(), source: z.enum(['GPS_CONFIRMED', 'MANUAL_ADJUSTED']) }),
      gpsFix: z.object({ lat: z.number(), lng: z.number(), accuracyM: z.number(), recordedAt: z.string().datetime(), isMock: z.boolean().optional() }).nullable().optional(),
      recipientName: z.string().optional(), note: z.string().optional(), photoKeys: z.array(z.string()).optional(),
    }),
  }),
  z.object({ type: z.literal('EXPENSE'), operationId: z.string().uuid(), payload: z.record(z.unknown()) }),
  z.object({ type: z.literal('GPS_BATCH'), operationId: z.string().uuid(), sessionId: z.string().uuid(), payload: z.object({ points: z.array(z.any()).max(500) }) }),
]);

syncRouter.post('/push', validate({ body: z.object({ deviceId: z.string(), operations: z.array(Op).max(200) }) }), async (req, res) => {
  const results: { operationId: string; status: 'APPLIED' | 'DUPLICATE' | 'CONFLICT' | 'REJECTED'; code?: string; message?: string; serverState?: unknown }[] = [];
  for (const op of req.body.operations as z.infer<typeof Op>[]) {
    try {
      if (op.type === 'JOB_STATUS') {
        const r = await updateStatus(req, op.jobId, { ...op.payload, toStatus: op.payload.toStatus as never, operationId: op.operationId });
        results.push({ operationId: op.operationId, status: r.replayed ? 'DUPLICATE' : 'APPLIED', serverState: { status: r.job.status, version: r.job.version } });
      } else if (op.type === 'JOB_COMPLETION') {
        const r = await submitCompletion(req, op.jobId, { ...op.payload, operationId: op.operationId });
        results.push({ operationId: op.operationId, status: r.replayed ? 'DUPLICATE' : 'APPLIED', serverState: { completionId: r.completion.id, flags: r.evidence?.flags } });
      } else if (op.type === 'EXPENSE') {
        const exists = await prisma.expense.findUnique({ where: { operationId: op.operationId } });
        if (exists) { results.push({ operationId: op.operationId, status: 'DUPLICATE', serverState: exists }); continue; }
        const e = await recordExpense(req, { ...(op.payload as unknown as RecordExpenseInput), operationId: op.operationId });
        results.push({ operationId: op.operationId, status: 'APPLIED', serverState: e });
      } else {
        const r = await ingestPhoneBatch(req.user!, op.sessionId, op.payload.points);
        results.push({ operationId: op.operationId, status: 'APPLIED', serverState: r });
      }
    } catch (e) {
      const err = e as AppError;
      results.push({ operationId: op.operationId, status: err.status === 409 ? 'CONFLICT' : 'REJECTED', code: err.code ?? 'ERROR', message: err.message });
    }
  }
  res.json({ results, serverTime: new Date().toISOString() });
});

/** Pull: everything the device needs to work offline (assigned jobs + minimal customer info). */
syncRouter.get('/pull', async (req, res, next) => {
  try {
    const since = req.query.since ? new Date(String(req.query.since)) : new Date(0);
    const jobs = await prisma.movingJob.findMany({
      where: { ...jobScopeWhere(req.user!), updatedAt: { gt: since }, status: { notIn: ['CANCELLED'] }, scheduledStart: { gte: new Date(Date.now() - 2 * 86400_000) } },
      include: { customer: { select: { id: true, fullName: true, primaryPhone: true, alternativePhone: true } }, vehicle: { select: { id: true, registrationNumber: true, name: true } }, assignments: { include: { employee: { select: { id: true, fullName: true, phone: true } } } }, inventoryItems: true },
    });
    const locIds = jobs.flatMap((j) => [j.pickupLocationId, j.destinationLocationId]);
    const locations = await prisma.location.findMany({ where: { id: { in: locIds } } });
    // Price fields deliberately omitted; the driver app never stores money data offline.
    res.json({ jobs: jobs.map(({ agreedPrice: _a, priceAdjustmentsTotal: _b, ...j }) => j), locations, serverTime: new Date().toISOString() });
  } catch (e) { next(e); }
});
