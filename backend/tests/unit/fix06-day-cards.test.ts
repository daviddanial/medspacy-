import { describe, expect, it } from 'vitest';
import { cardActions, cardOrder } from '../../src/modules/availability/day-appointments.js';

describe('Fix 06 — appointment cards on the calendar', () => {
  it('actions follow the status', () => {
    expect(cardActions({ status: 'PENDING', hasTruck: false, jobNumber: null })).toEqual({ confirm: true, assignTruck: true, openJob: false, edit: true, delete: true });
    expect(cardActions({ status: 'CONFIRMED', hasTruck: true, jobNumber: null })).toEqual({ confirm: false, assignTruck: false, openJob: false, edit: true, delete: true });
    expect(cardActions({ status: 'CONVERTED_TO_JOB', hasTruck: true, jobNumber: 'JOB-1' })).toEqual({ confirm: false, assignTruck: false, openJob: true, edit: true, delete: true });
    expect(cardActions({ status: 'CANCELLED', hasTruck: false, jobNumber: null }).assignTruck).toBe(false);
  });
  it('open appointments by time first, cancelled / completed last', () => {
    const at = (h: number) => new Date(Date.UTC(2031, 0, 1, h));
    const list = [
      { n: 'cancelled', status: 'CANCELLED', hasTruck: false, start: at(6) },
      { n: 'b', status: 'PENDING', hasTruck: false, start: at(9) },
      { n: 'a', status: 'CONFIRMED', hasTruck: true, start: at(7) },
      { n: 'done', status: 'COMPLETED', hasTruck: true, start: at(5) },
    ].sort(cardOrder);
    expect(list.map((x) => x.n)).toEqual(['a', 'b', 'done', 'cancelled']);
  });
});
