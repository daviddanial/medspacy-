/**
 * Pure, dependency-free job workflow. Mirrored in Flutter (features/moving_jobs/domain/job_status.dart)
 * so the app can validate offline, but the SERVER is authoritative.
 */
export const JOB_STATUSES = [
  'BOOKED', 'CONFIRMED', 'ASSIGNED', 'TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING',
  'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING', 'PENDING_APPROVAL', 'COMPLETED', 'CANCELLED',
] as const;
export type JobStatus = (typeof JOB_STATUSES)[number];

export type ServiceType = 'LOCAL_MOVE' | 'INTERCITY_MOVE' | 'OFFICE_MOVE' | 'PACKING_ONLY' | 'STORAGE' | 'LABOR_ONLY';

const FIELD_FLOW: JobStatus[] = ['TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING'];
const CANCELLABLE: JobStatus[] = ['BOOKED', 'CONFIRMED', 'ASSIGNED', 'TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP'];

const BASE: Record<JobStatus, JobStatus[]> = {
  BOOKED: ['CONFIRMED'],
  CONFIRMED: ['ASSIGNED', 'TEAM_EN_ROUTE'], // Fix 09: an assigned driver can start a confirmed job (no truck set yet)
  ASSIGNED: ['TEAM_EN_ROUTE', 'CONFIRMED'],
  TEAM_EN_ROUTE: ['ARRIVED_AT_PICKUP'],
  ARRIVED_AT_PICKUP: ['PACKING', 'LOADING'], // packing is optional
  PACKING: ['LOADING'],
  LOADING: ['IN_TRANSIT'],
  IN_TRANSIT: ['ARRIVED_AT_DESTINATION'],
  ARRIVED_AT_DESTINATION: ['UNLOADING'],
  UNLOADING: ['PENDING_APPROVAL', 'COMPLETED'],
  PENDING_APPROVAL: ['COMPLETED', 'UNLOADING'], // approve / send back
  COMPLETED: [],
  CANCELLED: [],
};

export function allowedNext(from: JobStatus, serviceType: ServiceType = 'LOCAL_MOVE'): JobStatus[] {
  const next = new Set(BASE[from]);
  if (CANCELLABLE.includes(from)) next.add('CANCELLED');
  // Packing-only / labor-only jobs finish at the pickup address.
  if ((serviceType === 'PACKING_ONLY' || serviceType === 'LABOR_ONLY') && (from === 'PACKING' || from === 'ARRIVED_AT_PICKUP')) {
    next.add('PENDING_APPROVAL');
    next.add('COMPLETED');
  }
  return [...next];
}

export function canTransition(from: JobStatus, to: JobStatus, serviceType?: ServiceType): boolean {
  return allowedNext(from, serviceType).includes(to);
}

/** Which role-level capability a transition needs. */
export type TransitionActor = 'FIELD' | 'OFFICE' | 'APPROVER';
export function requiredActor(from: JobStatus, to: JobStatus): TransitionActor {
  if (to === 'CANCELLED' || to === 'CONFIRMED' || to === 'ASSIGNED') return 'OFFICE';
  if (from === 'PENDING_APPROVAL') return 'APPROVER';
  if (to === 'COMPLETED') return 'APPROVER'; // direct completion only for approvers; field submits PENDING_APPROVAL
  return 'FIELD';
}

/**
 * Field crew submit completion: PENDING_APPROVAL when the company requires approval, else COMPLETED.
 */
export const completionTarget = (requiresApproval: boolean): JobStatus => (requiresApproval ? 'PENDING_APPROVAL' : 'COMPLETED');

/** Rank in the field flow, used to make offline replays idempotent ("already past this step"). */
export function flowRank(s: JobStatus): number {
  if (s === 'PENDING_APPROVAL') return 100;
  if (s === 'COMPLETED') return 101;
  const i = FIELD_FLOW.indexOf(s);
  return i >= 0 ? 10 + i : JOB_STATUSES.indexOf(s);
}

/** Timestamp column to stamp when entering a status. */
export const STATUS_TIMESTAMP: Partial<Record<JobStatus, string>> = {
  TEAM_EN_ROUTE: 'startedAt',
  ARRIVED_AT_PICKUP: 'arrivedPickupAt',
  IN_TRANSIT: 'departedPickupAt',
  ARRIVED_AT_DESTINATION: 'arrivedDestinationAt',
  PENDING_APPROVAL: 'completedAt',
  COMPLETED: 'completedAt',
  CANCELLED: 'cancelledAt',
};
