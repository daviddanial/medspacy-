import { Router, type Request } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { AppError, Conflict, NotFound } from '../../lib/errors.js';
import { validate } from '../../middleware/validate.js';
import { assertJobAccess, can, requireAnyPermission, requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { CREW_TASKS, finishProblem, minutesByTask, startProblem, type CrewTask } from './task-log-rules.js';

export const taskLogsRouter = Router();
const Id = z.object({ id: z.string().uuid() });

export const StartInput = z.object({
  task: z.enum(CREW_TASKS),
  startedAt: z.string().datetime().optional(), // omitted = now (tapped "Start now")
  employeeId: z.string().uuid().optional(), // a supervisor may log for crew on the same job
  note: z.string().trim().max(300).optional(),
  latitude: z.number().min(-90).max(90).optional(),
  longitude: z.number().min(-180).max(180).optional(),
  operationId: z.string().uuid(),
});

/** Shared by the route and the offline sync endpoint. */
export async function startTask(req: Request, jobId: string, input: z.infer<typeof StartInput>) {
  const user = req.user!;
  await assertJobAccess(user, jobId);
  const dup = await prisma.jobTaskLog.findUnique({ where: { operationId: input.operationId } });
  if (dup) return { log: dup, replayed: true };
  const job = await prisma.movingJob.findUnique({ where: { id: jobId }, include: { assignments: { where: { status: { notIn: ['DECLINED', 'REMOVED'] } } } } });
  if (!job) throw NotFound('Job');
  const me = job.assignments.find((a) => a.employeeId === user.employeeId);
  const employeeId = input.employeeId ?? user.employeeId;
  if (!employeeId || !job.assignments.some((a) => a.employeeId === employeeId)) throw new AppError(403, 'FORBIDDEN', 'That person is not on this job');
  if (employeeId !== user.employeeId && !(me?.role === 'SUPERVISOR' || can(user, P.JOBS_WRITE))) throw new AppError(403, 'FORBIDDEN', 'Only the job supervisor can log time for someone else');
  const now = new Date();
  const startedAt = input.startedAt ? new Date(input.startedAt) : now;
  const problem = startProblem(job, startedAt, now);
  if (problem) throw new AppError(422, 'INVALID_TIME', problem);
  const open = await prisma.jobTaskLog.findFirst({ where: { jobId, employeeId, task: input.task, endedAt: null, voidedAt: null } });
  if (open) throw Conflict('TASK_ALREADY_STARTED', `${input.task.toLowerCase()} is already running since ${open.startedAt.toISOString()}`, { logId: open.id });
  const log = await prisma.$transaction(async (tx) => {
    const l = await tx.jobTaskLog.create({
      data: { jobId, employeeId, task: input.task as CrewTask, startedAt, startSource: input.startedAt ? 'MANUAL' : 'NOW', note: input.note, latitude: input.latitude, longitude: input.longitude, recordedById: user.id, operationId: input.operationId },
    });
    await audit(tx, req, 'TASK_START', 'moving_job', jobId, null, { task: input.task, employeeId, startedAt });
    return l;
  });
  return { log, replayed: false };
}

export async function finishTask(req: Request, jobId: string, logId: string, endedAtIso?: string) {
  const user = req.user!;
  await assertJobAccess(user, jobId);
  const log = await prisma.jobTaskLog.findUnique({ where: { id: logId } });
  if (!log || log.jobId !== jobId || log.voidedAt) throw NotFound('Task log');
  if (log.employeeId !== user.employeeId && log.recordedById !== user.id && !can(user, P.JOBS_WRITE)) throw new AppError(403, 'FORBIDDEN', 'Not your task log');
  if (log.endedAt) return log; // idempotent
  const now = new Date();
  const endedAt = endedAtIso ? new Date(endedAtIso) : now;
  const problem = finishProblem(log.startedAt, endedAt, now);
  if (problem) throw new AppError(422, 'INVALID_TIME', problem);
  return prisma.jobTaskLog.update({ where: { id: logId }, data: { endedAt } });
}

taskLogsRouter.post('/jobs/:id/tasks', requirePermission(P.JOBS_TASKS_LOG), validate({ params: Id, body: StartInput }), async (req, res, next) => {
  try { const r = await startTask(req, req.params.id!, req.body); res.status(r.replayed ? 200 : 201).json(r); } catch (e) { next(e); }
});

taskLogsRouter.post('/jobs/:id/tasks/:logId/finish', requirePermission(P.JOBS_TASKS_LOG),
  validate({ params: Id.extend({ logId: z.string().uuid() }), body: z.object({ endedAt: z.string().datetime().optional() }) }),
  async (req, res, next) => { try { res.json(await finishTask(req, req.params.id!, req.params.logId!, req.body.endedAt)); } catch (e) { next(e); } });

/** Timeline for the job (crew on the job, dispatcher, admin). */
taskLogsRouter.get('/jobs/:id/tasks', requireAnyPermission(P.JOBS_READ_ASSIGNED, P.JOBS_READ_ALL), validate({ params: Id }), async (req, res, next) => {
  try {
    await assertJobAccess(req.user!, req.params.id!);
    const logs = await prisma.jobTaskLog.findMany({ where: { jobId: req.params.id, voidedAt: null }, orderBy: { startedAt: 'asc' } });
    const people = new Map((await prisma.employee.findMany({ where: { id: { in: logs.map((l) => l.employeeId) } }, select: { id: true, fullName: true } })).map((e) => [e.id, e.fullName]));
    res.json({
      logs: logs.map((l) => ({ id: l.id, task: l.task, employeeId: l.employeeId, employee: people.get(l.employeeId) ?? '?', startedAt: l.startedAt, endedAt: l.endedAt, source: l.startSource, note: l.note })),
      minutesByTask: minutesByTask(logs.map((l) => ({ task: l.task as CrewTask, startedAt: l.startedAt, endedAt: l.endedAt })), new Date()),
    });
  } catch (e) { next(e); }
});
