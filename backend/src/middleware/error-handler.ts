import type { NextFunction, Request, Response } from 'express';
import { ZodError } from 'zod';
import { Prisma } from '@prisma/client';
import { AppError } from '../lib/errors.js';
import { logger } from '../lib/logger.js';

export function errorHandler(err: unknown, req: Request, res: Response, _next: NextFunction) {
  if (err instanceof AppError) {
    return res.status(err.status).json({ error: { code: err.code, message: err.message, details: err.details }, requestId: req.requestId });
  }
  if (err instanceof ZodError) {
    return res.status(422).json({ error: { code: 'VALIDATION_FAILED', message: 'Invalid request', details: err.flatten() }, requestId: req.requestId });
  }
  if (err instanceof Prisma.PrismaClientKnownRequestError) {
    if (err.code === 'P2002') return res.status(409).json({ error: { code: 'DUPLICATE', message: 'Record already exists', details: err.meta } });
    if (err.code === 'P2025') return res.status(404).json({ error: { code: 'NOT_FOUND', message: 'Record not found' } });
  }
  const msg = String((err as Error)?.message ?? '');
  // Database-enforced business rules surface as friendly 409s.
  if (msg.includes('excl_employee_overlap')) return res.status(409).json({ error: { code: 'EMPLOYEE_SCHEDULE_CONFLICT', message: 'Employee already assigned to an overlapping job' } });
  if (msg.includes('excl_vehicle_overlap')) return res.status(409).json({ error: { code: 'VEHICLE_SCHEDULE_CONFLICT', message: 'Vehicle already booked for an overlapping job' } });
  if (msg.includes('Accounting period')) return res.status(409).json({ error: { code: 'PERIOD_CLOSED', message: msg } });

  logger.error({ err, requestId: req.requestId }, 'Unhandled error');
  res.status(500).json({ error: { code: 'INTERNAL', message: 'Unexpected error' }, requestId: req.requestId });
}
