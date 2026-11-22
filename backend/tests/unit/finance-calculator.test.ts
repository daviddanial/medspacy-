import { describe, expect, it } from 'vitest';
import { computeProfitAndLoss, jobBalance, salaryStatus, splitVat, pctChange } from '../../src/modules/reports/finance-calculator.js';

describe('jobBalance', () => {
  it('20,000 agreed with 5,000 advance => 15,000 outstanding, revenue unaffected', () => {
    expect(jobBalance('20000', '0', [{ type: 'ADVANCE', amount: '5000', method: 'CASH' }])).toEqual({ total: '20000.00', paid: '5000.00', outstanding: '15000.00', status: 'PARTIAL' });
  });
  it('multiple payments + refund', () => {
    const r = jobBalance('20000', '1500', [
      { type: 'ADVANCE', amount: '5000', method: 'CASH' },
      { type: 'FINAL', amount: '16500', method: 'TELEBIRR' },
      { type: 'REFUND', amount: '500', method: 'CASH' },
    ]);
    expect(r).toEqual({ total: '21500.00', paid: '21000.00', outstanding: '500.00', status: 'PARTIAL' });
  });
  it('decimal-safe (0.1 + 0.2)', () => {
    expect(jobBalance('0.30', '0', [{ type: 'PARTIAL', amount: '0.1', method: 'CASH' }, { type: 'PARTIAL', amount: '0.2', method: 'CASH' }]).status).toBe('PAID');
  });
});

describe('computeProfitAndLoss', () => {
  const base = {
    completedJobs: [
      { jobId: 'a', revenue: '20000', cashReceived: '5000', advanceReceived: '5000' },
      { jobId: 'b', revenue: '12000.50', cashReceived: '12000.50', advanceReceived: '0' },
    ],
    expenses: [
      { scope: 'DAILY' as const, kind: 'BONUS', categoryCode: 'BONUS_DRIVER', amount: '500' },
      { scope: 'DAILY' as const, kind: 'WAGE', categoryCode: 'LABOR', amount: '1200' },
      { scope: 'DAILY' as const, kind: 'FUEL', categoryCode: 'FUEL_DAILY', amount: '800.25' },
      { scope: 'MONTHLY' as const, kind: 'RENT', categoryCode: 'HOUSE_RENT', amount: '15000' },
      { scope: 'MONTHLY' as const, kind: 'FUEL', categoryCode: 'FUEL_MONTHLY', amount: '3000' },
    ],
    salaries: [{ grossSalary: '8000', allowances: '0', pensionEmployer: '880', amountPaid: '0' }],
    periodPayments: [
      { type: 'ADVANCE' as const, amount: '5000', method: 'CASH' },
      { type: 'FINAL' as const, amount: '12000.50', method: 'TELEBIRR' },
      { type: 'ADVANCE' as const, amount: '3000', method: 'CASH' }, // advance for a FUTURE job: cash, not revenue
    ],
  };
  const r = computeProfitAndLoss(base);

  it('revenue comes from completed jobs only (advances never added)', () => {
    expect(r.grossRevenue).toBe('32000.50');
    expect(r.paymentsReceived).toBe('20000.50');
    expect(r.advancePayments).toBe('8000.00');
    expect(r.outstandingOnPeriodJobs).toBe('15000.00');
  });
  it('expenses: daily + monthly + salary, each counted once', () => {
    expect(r.dailyExpenses).toBe('2500.25');
    expect(r.monthlyExpenses).toBe('18000.00');
    expect(r.salaries).toBe('8880.00');
    expect(r.totalExpenses).toBe('29380.25');
    expect(r.bonuses).toBe('500.00');
    expect(r.fuel).toBe('3800.25');
  });
  it('net profit and margin', () => {
    expect(r.netProfit).toBe('2620.25');
    expect(r.isLoss).toBe(false);
    expect(r.netMarginPct).toBe('8.2');
  });
  it('loss is flagged', () => {
    expect(computeProfitAndLoss({ ...base, completedJobs: [] }).isLoss).toBe(true);
  });
});

describe('helpers', () => {
  it('salary status', () => {
    expect(salaryStatus('9000', '0')).toBe('UNPAID');
    expect(salaryStatus('9000', '4000')).toBe('PARTIALLY_PAID');
    expect(salaryStatus('9000', '9000')).toBe('PAID');
  });
  it('VAT split (15%)', () => expect(splitVat('11500', '0.15')).toEqual({ base: '10000.00', vat: '1500.00', total: '11500.00' }));
  it('pct change', () => { expect(pctChange('120', '100')).toBe('20.0'); expect(pctChange('5', '0')).toBeNull(); });
});

import { scriptRuns } from '../../src/modules/reports/export.service.js';
describe('PDF script runs (Ethiopic font has no Latin/digit glyphs)', () => {
  it('splits Amharic and Latin, punctuation goes to the Latin font', () => {
    expect(scriptRuns('የቤት ኪራይ (House rent) 15,000')).toEqual([
      { text: 'የቤት ኪራይ ', ethiopic: true },
      { text: '(House rent) 15,000', ethiopic: false },
    ]);
  });
});
