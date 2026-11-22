import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { BadRequest, Conflict, NotFound } from '../../lib/errors.js';
import { PinnedLocationInput, pinProblems } from '../../lib/location-pin.js';
import { validate } from '../../middleware/validate.js';
import { requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';

/**
 * Dispatchers add/fix the map pin of a pickup or destination (e.g. old jobs created before Fix 01,
 * flagged by the "missing map pins" dashboard counter). Pins of finished jobs are frozen.
 */
export const locationsRouter = Router();

locationsRouter.patch('/:id', requirePermission(P.JOBS_WRITE),
  validate({ params: z.object({ id: z.string().uuid() }), body: PinnedLocationInput.partial().extend({ latitude: z.number().min(-90).max(90), longitude: z.number().min(-180).max(180), pinSource: PinnedLocationInput.shape.pinSource }) }),
  async (req, res, next) => {
    try {
      const p = pinProblems(req.body.latitude, req.body.longitude);
      if (p.length) throw BadRequest('INVALID_PIN', `Pin rejected: ${p.join(', ')}`);
      const loc = await prisma.location.findUnique({ where: { id: req.params.id } });
      if (!loc) throw NotFound('Location');
      const closed = await prisma.movingJob.count({
        where: { OR: [{ pickupLocationId: loc.id }, { destinationLocationId: loc.id }], status: { in: ['COMPLETED', 'PENDING_APPROVAL'] } },
      });
      if (closed) throw Conflict('LOCATION_FROZEN', 'This address belongs to a finished job; its pin can no longer change');
      const updated = await prisma.$transaction(async (tx) => {
        const u = await tx.location.update({ where: { id: loc.id }, data: { ...req.body, pinnedById: req.user!.id } });
        await audit(tx, req, 'UPDATE', 'location', loc.id, { lat: loc.latitude, lng: loc.longitude }, { lat: u.latitude, lng: u.longitude, source: u.pinSource });
        return u;
      });
      res.json(updated);
    } catch (e) { next(e); }
  });
