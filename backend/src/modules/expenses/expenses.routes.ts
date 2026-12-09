import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma.js';
import { validate } from '../../middleware/validate.js';
import { requireAnyPermission, requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import * as svc from './expenses.service.js';

export const expensesRouter = Router();
const Money = z.string().regex(/^\d+(\.\d{1,2})?$/);
const Method = z.enum(['CASH', 'TELEBIRR', 'CBE_BIRR', 'BANK_TRANSFER', 'CHEQUE', 'M_PESA', 'OTHER']);

expensesRouter.get('/categories', requireAnyPermission(P.EXPENSES_RECORD_JOB, P.EXPENSES_RECORD_ANY), async (_req, res, next) => {
  try { res.json(await prisma.expenseCategory.findMany({ where: { isActive: true }, orderBy: { sortOrder: 'asc' } })); } catch (e) { next(e); }
});

/** Fix 09: GET /expenses/mine — what I recorded, with its approval status and photo count. */
expensesRouter.get('/mine', requireAnyPermission(P.EXPENSES_RECORD_JOB, P.EXPENSES_RECORD_ANY, P.EXPENSES_RECORD_VEHICLE), async (req, res, next) => {
  try { res.json(await svc.myExpenses(req.user!.id)); } catch (e) { next(e); }
});

expensesRouter.post('/', requireAnyPermission(P.EXPENSES_RECORD_JOB, P.EXPENSES_RECORD_ANY, P.EXPENSES_RECORD_VEHICLE),
  validate({ body: z.object({
    categoryId: z.string().uuid(), amount: Money, expenseDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/), paymentMethod: Method,
    jobId: z.string().uuid().optional(), employeeId: z.string().uuid().optional(), vehicleId: z.string().uuid().optional(),
    vendor: z.string().max(200).optional(), receiptNumber: z.string().max(100).optional(), description: z.string().max(2000).optional(),
    cashAdvanceId: z.string().uuid().optional(), attachmentKey: z.string().optional(), operationId: z.string().uuid(),
    fuel: z.object({ vehicleId: z.string().uuid(), litres: Money, pricePerLitre: Money, odometerKm: z.number().int().min(0), station: z.string().optional(), isFullTank: z.boolean().optional(), filledAt: z.string().datetime() }).optional(),
  }) }),
  async (req, res, next) => { try { res.status(201).json(await svc.recordExpense(req, req.body)); } catch (e) { next(e); } });

/** Fix 07 — the daily sheet: several lines + total, saved together. */
expensesRouter.post('/sheet', requireAnyPermission(P.EXPENSES_RECORD_JOB, P.EXPENSES_RECORD_ANY),
  validate({ body: z.object({
    expenseDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/), paymentMethod: Method, jobId: z.string().uuid().optional(), vehicleId: z.string().uuid().optional(),
    note: z.string().max(500).optional(), operationId: z.string().uuid(),
    lines: z.array(z.object({ categoryId: z.string().uuid(), amount: Money, description: z.string().max(300).optional(), employeeId: z.string().uuid().optional() })).min(1).max(30),
  }) }),
  async (req, res, next) => { try { const r = await svc.recordExpenseSheet(req, req.body); res.status(r.replayed ? 200 : 201).json(r); } catch (e) { next(e); } });

expensesRouter.post('/:id/decision', requirePermission(P.EXPENSES_APPROVE),
  validate({ params: z.object({ id: z.string().uuid() }), body: z.object({ decision: z.enum(['APPROVED', 'REJECTED']), reason: z.string().max(500).optional() }) }),
  async (req, res, next) => { try { res.json(await svc.decideExpense(req, req.params.id!, req.body.decision, req.body.reason)); } catch (e) { next(e); } });

expensesRouter.post('/:id/void', requirePermission(P.EXPENSES_APPROVE),
  validate({ params: z.object({ id: z.string().uuid() }), body: z.object({ reason: z.string().min(5) }) }),
  async (req, res, next) => { try { await svc.voidExpense(req, req.params.id!, req.body.reason); res.status(204).end(); } catch (e) { next(e); } });
