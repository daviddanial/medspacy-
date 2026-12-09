/**
 * Fix 05 (D) — PURE rules for optional crew task times (unit-tested). Logging is never required:
 * a job can be finished and confirmed with zero task logs.
 */
export const CREW_TASKS = ['PACKING', 'LOADING', 'UNLOADING', 'UNPACKING', 'ASSEMBLY', 'OTHER'] as const;
export type CrewTask = (typeof CREW_TASKS)[number];

const MIN = 60_000, HOUR = 60 * MIN;

export interface JobWindow { scheduledStart: Date; scheduledEnd: Date; status: string; completedAt?: Date | null }

/** Returns a reason when the time is not acceptable, else null. */
export function startProblem(job: JobWindow, startedAt: Date, now: Date): string | null {
  if (job.status === 'CANCELLED') return 'This job was cancelled';
  if (startedAt.getTime() > now.getTime() + 5 * MIN) return 'The start time is in the future';
  if (startedAt.getTime() < job.scheduledStart.getTime() - 12 * HOUR) return 'The start time is long before this job was scheduled';
  const latest = (job.completedAt ?? job.scheduledEnd).getTime() + 24 * HOUR;
  if (startedAt.getTime() > latest) return 'The start time is long after this job ended';
  if (job.completedAt && now.getTime() > job.completedAt.getTime() + 24 * HOUR) return 'Task times can be added up to 24 hours after the job is completed';
  return null;
}

export function finishProblem(startedAt: Date, endedAt: Date, now: Date): string | null {
  if (endedAt.getTime() < startedAt.getTime()) return 'The finish time is before the start time';
  if (endedAt.getTime() > now.getTime() + 5 * MIN) return 'The finish time is in the future';
  if (endedAt.getTime() - startedAt.getTime() > 24 * HOUR) return 'A task cannot last more than 24 hours';
  return null;
}

/** Minutes worked per task for a list of logs (open logs count up to `now`). */
export function minutesByTask(logs: { task: CrewTask; startedAt: Date; endedAt: Date | null }[], now: Date): Partial<Record<CrewTask, number>> {
  const out: Partial<Record<CrewTask, number>> = {};
  for (const l of logs) out[l.task] = (out[l.task] ?? 0) + Math.max(0, Math.round(((l.endedAt ?? now).getTime() - l.startedAt.getTime()) / MIN));
  return out;
}
