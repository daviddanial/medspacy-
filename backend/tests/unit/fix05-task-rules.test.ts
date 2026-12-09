import { describe, expect, it } from 'vitest';
import { finishProblem, minutesByTask, startProblem } from '../../src/modules/task-logs/task-log-rules.js';

const job = { scheduledStart: new Date('2031-03-10T06:00:00Z'), scheduledEnd: new Date('2031-03-10T12:00:00Z'), status: 'IN_PROGRESS' };
const now = new Date('2031-03-10T08:00:00Z');

describe('Fix 05 — optional crew task time rules', () => {
  it('accepts now and a picked earlier time on the job day', () => {
    expect(startProblem(job, now, now)).toBeNull();
    expect(startProblem(job, new Date('2031-03-10T06:10:00Z'), now)).toBeNull();
  });
  it('rejects future, far-before and cancelled', () => {
    expect(startProblem(job, new Date('2031-03-10T09:00:00Z'), now)).toMatch(/future/);
    expect(startProblem(job, new Date('2031-03-09T12:00:00Z'), now)).toMatch(/before/);
    expect(startProblem({ ...job, status: 'CANCELLED' }, now, now)).toMatch(/cancelled/);
  });
  it('closes the window 24 h after completion', () => {
    const done = { ...job, status: 'COMPLETED', completedAt: new Date('2031-03-10T12:00:00Z') };
    expect(startProblem(done, new Date('2031-03-10T07:00:00Z'), new Date('2031-03-11T11:00:00Z'))).toBeNull();
    expect(startProblem(done, new Date('2031-03-10T07:00:00Z'), new Date('2031-03-11T13:00:00Z'))).toMatch(/24 hours/);
  });
  it('finish must be after start, not in the future, under 24 h', () => {
    const s = new Date('2031-03-10T06:00:00Z');
    expect(finishProblem(s, new Date('2031-03-10T07:30:00Z'), now)).toBeNull();
    expect(finishProblem(s, new Date('2031-03-10T05:00:00Z'), now)).toMatch(/before/);
    expect(finishProblem(s, new Date('2031-03-10T10:00:00Z'), now)).toMatch(/future/);
  });
  it('sums minutes per task, open logs up to now', () => {
    expect(minutesByTask([
      { task: 'PACKING', startedAt: new Date('2031-03-10T06:00:00Z'), endedAt: new Date('2031-03-10T07:30:00Z') },
      { task: 'PACKING', startedAt: new Date('2031-03-10T07:40:00Z'), endedAt: new Date('2031-03-10T07:50:00Z') },
      { task: 'LOADING', startedAt: new Date('2031-03-10T07:30:00Z'), endedAt: null },
    ], now)).toEqual({ PACKING: 100, LOADING: 30 });
  });
});
