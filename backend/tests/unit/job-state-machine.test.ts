import { describe, expect, it } from 'vitest';
import { allowedNext, canTransition, completionTarget, requiredActor, flowRank } from '../../src/modules/jobs/job-state-machine.js';

describe('job state machine', () => {
  it('happy path', () => {
    const path = ['BOOKED', 'CONFIRMED', 'ASSIGNED', 'TEAM_EN_ROUTE', 'ARRIVED_AT_PICKUP', 'PACKING', 'LOADING', 'IN_TRANSIT', 'ARRIVED_AT_DESTINATION', 'UNLOADING', 'PENDING_APPROVAL', 'COMPLETED'] as const;
    for (let i = 1; i < path.length; i++) expect(canTransition(path[i - 1]!, path[i]!)).toBe(true);
  });
  it('cannot skip steps or reopen', () => {
    expect(canTransition('ASSIGNED', 'IN_TRANSIT')).toBe(false);
    expect(allowedNext('COMPLETED')).toEqual([]);
    expect(canTransition('IN_TRANSIT', 'CANCELLED')).toBe(false);
  });
  it('packing-only finishes at pickup', () => {
    expect(canTransition('PACKING', 'PENDING_APPROVAL', 'PACKING_ONLY')).toBe(true);
    expect(canTransition('PACKING', 'PENDING_APPROVAL', 'LOCAL_MOVE')).toBe(false);
  });
  it('actors', () => {
    expect(requiredActor('UNLOADING', 'PENDING_APPROVAL')).toBe('FIELD');
    expect(requiredActor('PENDING_APPROVAL', 'COMPLETED')).toBe('APPROVER');
    expect(requiredActor('BOOKED', 'CANCELLED')).toBe('OFFICE');
    expect(completionTarget(true)).toBe('PENDING_APPROVAL');
  });
  it('replay ordering', () => expect(flowRank('IN_TRANSIT')).toBeGreaterThan(flowRank('LOADING')));
});
