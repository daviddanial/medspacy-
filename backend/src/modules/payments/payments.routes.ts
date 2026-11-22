import { Router } from 'express';
import { z } from 'zod';
import { validate } from '../../middleware/validate.js';
import { requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import * as svc from './payments.service.js';

export const paymentsRouter = Router();
const Money = z.string().regex(/^\d+(\.\d{1,2})?$/);

paymentsRouter.post('/', requirePermission(P.PAYMENTS_RECORD),
  validate({ body: z.object({
    jobId: z.string().uuid().optional(), appointmentId: z.string().uuid().optional(),
    type: z.enum(['ADVANCE', 'PARTIAL', 'FINAL']), method: z.enum(['CASH', 'TELEBIRR', 'CBE_BIRR', 'BANK_TRANSFER', 'CHEQUE', 'M_PESA', 'OTHER']),
    amount: Money, transactionRef: z.string().max(100).optional(), receivedAt: z.string().datetime(), notes: z.string().max(1000).optional(), operationId: z.string().uuid(),
  }) }),
  async (req, res, next) => { try { res.status(201).json(await svc.recordPayment(req, req.body)); } catch (e) { next(e); } });

paymentsRouter.post('/:id/reverse', requirePermission(P.PAYMENTS_REVERSE),
  validate({ params: z.object({ id: z.string().uuid() }), body: z.object({ reason: z.string().min(5) }) }),
  async (req, res, next) => { try { res.status(201).json(await svc.reversePayment(req, req.params.id!, req.body.reason)); } catch (e) { next(e); } });
