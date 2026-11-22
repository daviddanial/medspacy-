/**
 * ONE definition of "scheduled / in progress / awaiting confirmation / completed", shared by the
 * dashboard counters, the job list filters and the reports. A dashboard number and the list it
 * opens can therefore never disagree (tested in dashboard.api.test.ts).
 *
 * Fix 01: "in progress" previously counted only TEAM_EN_ROUTE..UNLOADING. Jobs that were assigned
 * and jobs whose driver had finished but which nobody had confirmed were invisible.
 */
import { JOB_STATUSES, type JobStatus } from './job-state-machine.js';

export const JOB_BUCKETS = ['SCHEDULED', 'IN_PROGRESS', 'AWAITING_CONFIRMATION', 'COMPLETED', 'CANCELLED'] as const;
export type JobBucket = (typeof JOB_BUCKETS)[number];

export const BUCKET_OF: Record<JobStatus, JobBucket> = {
  BOOKED: 'SCHEDULED',
  CONFIRMED: 'SCHEDULED',
  ASSIGNED: 'SCHEDULED',
  TEAM_EN_ROUTE: 'IN_PROGRESS',
  ARRIVED_AT_PICKUP: 'IN_PROGRESS',
  PACKING: 'IN_PROGRESS',
  LOADING: 'IN_PROGRESS',
  IN_TRANSIT: 'IN_PROGRESS',
  ARRIVED_AT_DESTINATION: 'IN_PROGRESS',
  UNLOADING: 'IN_PROGRESS',
  PENDING_APPROVAL: 'AWAITING_CONFIRMATION', // driver says "done", dispatcher has not confirmed yet
  COMPLETED: 'COMPLETED',
  CANCELLED: 'CANCELLED',
};

/** Open work = everything not completed/cancelled. Used for "active jobs" and vehicle availability. */
export const OPEN_BUCKETS: JobBucket[] = ['SCHEDULED', 'IN_PROGRESS', 'AWAITING_CONFIRMATION'];

export const statusesIn = (bucket: JobBucket): JobStatus[] => JOB_STATUSES.filter((s) => BUCKET_OF[s] === bucket);
