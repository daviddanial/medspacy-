import { describe, expect, it } from 'vitest';
import { allocateEvenly } from '../../src/modules/reports/pnl-period.service.js';
import { sum, toMoneyString } from '../../src/lib/money.js';

describe('spreading monthly costs over days (cent-exact)', () => {
  it('15,000 rent over 30 days = 500.00 a day', () => {
    const a = allocateEvenly('15000', 30);
    expect(new Set(a)).toEqual(new Set(['500.00']));
  });
  it('remainders go to the first days and the total is exact', () => {
    const a = allocateEvenly('100.00', 31);
    expect(a[0]).toBe('3.23');
    expect(a[30]).toBe('3.22');
    expect(toMoneyString(sum(a))).toBe('100.00');
    for (const [amount, n] of [['8880.00', 28], ['0.05', 30], ['12345.67', 31], ['1', 29]] as const) {
      expect(toMoneyString(sum(allocateEvenly(amount, n)))).toBe(toMoneyString(sum([amount])));
    }
  });
  it('negative adjustments keep their sign', () => {
    expect(toMoneyString(sum(allocateEvenly('-10.00', 3)))).toBe('-10.00');
  });
});
