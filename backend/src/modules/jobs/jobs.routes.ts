import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma.js';
import { validate } from '../../middleware/validate.js';
import { requirePermission, requireAnyPermission, jobScopeWhere, redactJob, assertJobAccess } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { dualDate } from '../../lib/business-time.js';
import { completionBucket, COMPLETION_COLORS } from '../../lib/completion-color.js';
import { JOB_STATUSES } from './job-state-machine.js';
import { JOB_BUCKETS, statusesIn } from './job-buckets.js';
import * as svc from './jobs.service.js';
import { BadRequest, Conflict, NotFound } from '../../lib/errors.js';
import { audit } from '../../lib/audit.js';

export const jobsRouter = Router();
const Uuid = z.string().uuid();

const ListQuery = z.object({
  status: z.enum(JOB_STATUSES).optional(),
  from: z.string().datetime().optional(),
  to: z.string().datetime().optional(),
  q: z.string().max(100).optional(),
  driverId: Uuid.optional(),
  supervisorId: Uuid.optional(),
  bucket: z.enum(JOB_BUCKETS).optional(),
  scheduledFrom: z.string().datetime().optional(),
  scheduledTo: z.string().datetime().optional(),
  completedFrom: z.string().datetime().optional(),
  completedTo: z.string().datetime().optional(),
  excludeCancelled: z.coerce.boolean().optional(),
  missingPins: z.coerce.boolean().optional(),
  page: z.coerce.number().int().min(1).default(1),
  pageSize: z.coerce.number().int().min(1).max(100).default(20),
});

jobsRouter.get('/', requireAnyPermission(P.JOBS_READ_ALL, P.JOBS_READ_ASSIGNED), validate({ query: ListQuery }), async (req, res, next) => {
  try {
    const q = req.query as unknown as z.infer<typeof ListQuery>;
    const missingPinIds = q.missingPins
      ? (await prisma.$queryRaw<{ id: string }[]>`
          SELECT j.id FROM moving_jobs j JOIN locations p ON p.id = j.pickup_location_id JOIN locations d ON d.id = j.destination_location_id
          WHERE j.status NOT IN ('COMPLETED','CANCELLED') AND (p.latitude IS NULL OR d.latitude IS NULL)`).map((r) => r.id)
      : null;
    const sFrom = q.scheduledFrom ?? q.from, sTo = q.scheduledTo ?? q.to;
    const where = {
      deletedAt: null,
      ...jobScopeWhere(req.user!),
      ...(q.status && { status: q.status }),
      ...(q.bucket && !q.status && { status: { in: statusesIn(q.bucket) } }),
      ...(q.excludeCancelled && !q.status && !q.bucket && { status: { not: 'CANCELLED' as const } }),
      ...((sFrom || sTo) && { scheduledStart: { gte: sFrom ? new Date(sFrom) : undefined, lt: sTo ? new Date(sTo) : undefined } }),
      ...((q.completedFrom || q.completedTo) && { completedAt: { gte: q.completedFrom ? new Date(q.completedFrom) : undefined, lt: q.completedTo ? new Date(q.completedTo) : undefined } }),
      ...(missingPinIds && { id: { in: missingPinIds } }),
      ...(q.q && { OR: [{ number: { contains: q.q, mode: 'insensitive' as const } }, { customer: { fullName: { contains: q.q, mode: 'insensitive' as const } } }] }),
      ...(q.driverId && { assignments: { some: { employeeId: q.driverId, role: 'DRIVER' as const } } }),
      ...(q.supervisorId && { assignments: { some: { employeeId: q.supervisorId, role: 'SUPERVISOR' as const } } }),
    };
    const [items, total] = await Promise.all([
      prisma.movingJob.findMany({
        where, orderBy: { scheduledStart: 'asc' }, skip: (q.page - 1) * q.pageSize, take: q.pageSize,
        include: { customer: true, vehicle: { select: { id: true, registrationNumber: true, name: true } }, assignments: { include: { employee: { select: { id: true, fullName: true, phone: true } } } } },
      }),
      prisma.movingJob.count({ where }),
    ]);
    const locs = await prisma.location.findMany({
      where: { id: { in: items.flatMap((j) => [j.pickupLocationId, j.destinationLocationId]) } },
    });
    const locById = new Map(locs.map((l) => [l.id, l]));
    res.json({
      items: items.map((j) => redactJob(req.user!, {
        ...j,
        pickup: locById.get(j.pickupLocationId),
        destination: locById.get(j.destinationLocationId),
        myAssignmentStatus: j.assignments.find((a) => a.employeeId === req.user!.employeeId)?.status ?? null,
        title: `${j.number} — ${j.customer.fullName}`,
        schedule: dualDate(j.scheduledStart),
      })),
      page: q.page, pageSize: q.pageSize, total,
    });
  } catch (e) { next(e); }
});

/** Completed works list, grouped by Addis-local completion date, with colour bucket + text label. */
jobsRouter.get('/completed', requireAnyPermission(P.JOBS_READ_ALL, P.JOBS_READ_ASSIGNED),
  validate({ query: z.object({ from: z.string().datetime().optional(), to: z.string().datetime().optional(), q: z.string().optional(), driverId: Uuid.optional(), supervisorId: Uuid.optional() }) }),
  async (req, res, next) => {
    try {
      const q = req.query as Record<string, string | undefined>;
      const jobs = await prisma.movingJob.findMany({
        where: {
          status: 'COMPLETED', deletedAt: null, ...jobScopeWhere(req.user!),
          completedAt: { gte: q.from ? new Date(q.from) : undefined, lt: q.to ? new Date(q.to) : undefined },
          ...(q.q && { customer: { fullName: { contains: q.q, mode: 'insensitive' as const } } }),
          ...(q.driverId && { assignments: { some: { employeeId: q.driverId, role: 'DRIVER' as const } } }),
          ...(q.supervisorId && { assignments: { some: { employeeId: q.supervisorId, role: 'SUPERVISOR' as const } } }),
        },
        orderBy: { completedAt: 'desc' },
        take: 500,
        include: { customer: true, assignments: { include: { employee: { select: { fullName: true } } } } },
      });
      const financials = await prisma.$queryRaw<{ job_id: string; cash_received: string; outstanding: string }[]>`
        SELECT job_id, cash_received::text, outstanding::text FROM v_job_financials WHERE job_id = ANY(${jobs.map((j) => j.id)}::uuid[])`;
      const fin = new Map(financials.map((f) => [f.job_id, f]));
      const now = new Date();
      const groups = new Map<string, unknown[]>();
      for (const j of jobs) {
        const d = dualDate(j.completedAt!);
        const bucket = completionBucket(j.completedAt!, now);
        const f = fin.get(j.id);
        const outstanding = f ? Number(f.outstanding) : 0;
        const row = redactJob(req.user!, {
          ...j,
          completion: d,
          colorBucket: bucket,
          color: COMPLETION_COLORS[bucket],
          paymentStatus: outstanding <= 0 ? 'PAID' : f && Number(f.cash_received) > 0 ? 'PARTIAL' : 'UNPAID',
          outstanding: f?.outstanding,
          supervisor: j.assignments.find((a) => a.role === 'SUPERVISOR')?.employee.fullName,
          driver: j.assignments.find((a) => a.role === 'DRIVER')?.employee.fullName,
        });
        const list = groups.get(d.gregorian) ?? [];
        list.push(row);
        groups.set(d.gregorian, list);
      }
      res.json({ groups: [...groups.entries()].map(([date, items]) => ({ date, items })) });
    } catch (e) { next(e); }
  });

/** Driver (or supervisor/packer) acknowledges an assigned job before field work starts. */
jobsRouter.post('/:id/accept', requirePermission(P.JOBS_READ_ASSIGNED), validate({ params: z.object({ id: Uuid }) }), async (req, res, next) => {
  try {
    if (!req.user!.employeeId) throw BadRequest('NO_EMPLOYEE', 'This account is not linked to an employee');
    const assignment = await prisma.jobAssignment.findUnique({
      where: { jobId_employeeId: { jobId: req.params.id!, employeeId: req.user!.employeeId } },
    });
    if (!assignment) throw NotFound('Assignment');
    const job = await prisma.movingJob.findUnique({ where: { id: req.params.id! }, select: { number: true } });
    if (!job) throw NotFound('Job');
    if (['DECLINED', 'REMOVED'].includes(assignment.status)) throw Conflict('ASSIGNMENT_CLOSED', `Assignment is ${assignment.status}`);
    if (assignment.status !== 'CONFIRMED') {
      await prisma.$transaction(async (tx) => {
        await tx.jobAssignment.update({ where: { id: assignment.id }, data: { status: 'CONFIRMED' } });
        await audit(tx, req, 'UPDATE', 'job_assignment', assignment.id, { status: assignment.status }, { status: 'CONFIRMED' });
      });
    }
    res.json({ jobId: req.params.id!, jobNumber: job.number, assignmentStatus: 'CONFIRMED' });
  } catch (e) { next(e); }
});

jobsRouter.get('/:id', validate({ params: z.object({ id: Uuid }) }), async (req, res, next) => {
  try {
    await assertJobAccess(req.user!, req.params.id!);
    const job = await prisma.movingJob.findUniqueOrThrow({
      where: { id: req.params.id },
      include: {
        customer: true, vehicle: true, assignments: { include: { employee: true } },
        statusHistory: { orderBy: { occurredAt: 'asc' } }, attachments: true, inventoryItems: true,
        payments: true, expenses: { include: { category: true } },
      },
    });
    const [pickup, destination] = await Promise.all([
      prisma.location.findUnique({ where: { id: job.pickupLocationId } }),
      prisma.location.findUnique({ where: { id: job.destinationLocationId } }),
    ]);
    const [fin] = await prisma.$queryRaw<{ revenue: string; cash_received: string; advance_received: string; outstanding: string }[]>`
      SELECT revenue::text, cash_received::text, advance_received::text, outstanding::text FROM v_job_financials WHERE job_id = ${job.id}::uuid`;
    res.json(redactJob(req.user!, {
      ...job, pickup, destination, schedule: dualDate(job.scheduledStart),
      myAssignmentStatus: job.assignments.find((a) => a.employeeId === req.user!.employeeId)?.status ?? null,
      revenue: fin?.revenue, cashReceived: fin?.cash_received, advanceReceived: fin?.advance_received, outstanding: fin?.outstanding,
    }));
  } catch (e) { next(e); }
});

jobsRouter.post('/from-appointment/:appointmentId', requirePermission(P.JOBS_WRITE),
  validate({ params: z.object({ appointmentId: Uuid }), body: z.object({ serviceType: z.enum(['LOCAL_MOVE', 'INTERCITY_MOVE', 'OFFICE_MOVE', 'PACKING_ONLY', 'STORAGE', 'LABOR_ONLY']).optional(), description: z.string().max(2000).optional() }) }),
  async (req, res, next) => {
    try { res.status(201).json(await svc.convertAppointment(req, req.params.appointmentId!, req.body)); } catch (e) { next(e); }
  });

jobsRouter.post('/:id/assignments', requirePermission(P.JOBS_ASSIGN),
  validate({ params: z.object({ id: Uuid }), body: z.object({ crew: z.array(z.object({ employeeId: Uuid, role: z.enum(['SUPERVISOR', 'DRIVER', 'PACKER', 'LABORER', 'HELPER']) })).min(1).max(30) }) }),
  async (req, res, next) => {
    try {
      await prisma.$transaction((tx) => svc.assignCrewTx(tx, req, req.params.id!, req.body.crew));
      res.status(204).end();
    } catch (e) { next(e); }
  });

jobsRouter.put('/:id/vehicle', requirePermission(P.JOBS_ASSIGN),
  validate({ params: z.object({ id: Uuid }), body: z.object({ vehicleId: Uuid }) }),
  async (req, res, next) => {
    try { res.json(await svc.assignVehicle(req, req.params.id!, req.body.vehicleId)); } catch (e) { next(e); }
  });

jobsRouter.post('/:id/status', requireAnyPermission(P.JOBS_STATUS_UPDATE, P.JOBS_WRITE, P.JOBS_COMPLETE_APPROVE),
  validate({
    params: z.object({ id: Uuid }),
    body: z.object({
      toStatus: z.enum(JOB_STATUSES), occurredAt: z.string().datetime(), operationId: z.string().uuid(),
      latitude: z.number().min(-90).max(90).optional(), longitude: z.number().min(-180).max(180).optional(),
      note: z.string().max(2000).optional(), expectedVersion: z.number().int().optional(),
    }),
  }),
  async (req, res, next) => {
    try { res.json(await svc.updateStatus(req, req.params.id!, req.body)); } catch (e) { next(e); }
  });
