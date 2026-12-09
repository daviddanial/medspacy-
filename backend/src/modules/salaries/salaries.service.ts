import type { Request } from 'express';
import { financialTx } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { Conflict, NotFound, BadRequest } from '../../lib/errors.js';
import { money, toMoneyString } from '../../lib/money.js';
import { salaryStatus } from '../reports/finance-calculator.js';

/**
 * Ethiopian payroll helpers (rates configurable; verify against current Proclamation before go-live):
 *  - Employee pension 7%, employer pension 11% (private organisations — confirm current rates).
 *  - Employment income tax: progressive monthly brackets (PAYE_BRACKETS reflect the 2025 amendment as
 *    understood at writing time — MUST be confirmed by the accountant). Move to settings, not code,
 *    once confirmed with the company's accountant.
 */
export const PAYE_BRACKETS: { upTo: number | null; rate: number; deduction: number }[] = [
  { upTo: 2000, rate: 0, deduction: 0 },
  { upTo: 4000, rate: 0.15, deduction: 300 },
  { upTo: 7000, rate: 0.2, deduction: 500 },
  { upTo: 10000, rate: 0.25, deduction: 850 },
  { upTo: 14000, rate: 0.3, deduction: 1350 },
  { upTo: null, rate: 0.35, deduction: 2050 },
];

export function computePaye(taxable: string): string {
  const t = money(taxable);
  const b = PAYE_BRACKETS.find((x) => x.upTo === null || t.lte(x.upTo))!;
  const tax = t.times(b.rate).minus(b.deduction);
  return toMoneyString(tax.isNegative() ? money(0) : tax);
}

export async function createSalaryRecord(req: Request, input: {
  employeeId: string; periodYear: number; periodMonth: number; position: string;
  grossSalary: string; allowances?: string; deductions?: string; adjustmentReason?: string;
}) {
  return financialTx(async (tx) => {
    const emp = await tx.employee.findUnique({ where: { id: input.employeeId } });
    if (!emp) throw NotFound('Employee');
    if (emp.employmentType === 'CASUAL') throw BadRequest('CASUAL_NO_SALARY', 'Casual laborers are paid per job via LABOR expenses, not salary');

    const existing = await tx.salaryRecord.findMany({ where: { employeeId: input.employeeId, periodYear: input.periodYear, periodMonth: input.periodMonth } });
    if (existing.length && !input.adjustmentReason) {
      throw Conflict('DUPLICATE_SALARY', 'A salary record already exists for this employee and month. Provide an adjustment reason to add an adjustment.');
    }
    const gross = money(input.grossSalary);
    const allowances = money(input.allowances ?? 0);
    const pensionEmp = gross.times(0.07);
    const pensionEr = gross.times(0.11);
    const tax = money(computePaye(toMoneyString(gross.plus(allowances))));
    const net = gross.plus(allowances).minus(pensionEmp).minus(tax).minus(money(input.deductions ?? 0));

    const rec = await tx.salaryRecord.create({
      data: {
        employeeId: input.employeeId, periodYear: input.periodYear, periodMonth: input.periodMonth, position: input.position,
        grossSalary: toMoneyString(gross), allowances: toMoneyString(allowances), deductions: input.deductions ?? '0',
        incomeTax: toMoneyString(tax), pensionEmployee: toMoneyString(pensionEmp), pensionEmployer: toMoneyString(pensionEr),
        netPayable: toMoneyString(net), adjustmentSeq: existing.length, adjustmentReason: input.adjustmentReason,
        createdById: req.user!.id,
      },
    });
    await audit(tx, req, 'CREATE', 'salary_record', rec.id, null, rec);
    return rec;
  });
}

export async function paySalary(req: Request, salaryRecordId: string, input: { amount: string; paidAt: string; method: 'CASH' | 'BANK_TRANSFER' | 'TELEBIRR' | 'CBE_BIRR' | 'OTHER'; reference?: string }) {
  return financialTx(async (tx) => {
    const rec = await tx.salaryRecord.findUnique({ where: { id: salaryRecordId } });
    if (!rec) throw NotFound('Salary record');
    const newPaid = money(rec.amountPaid).plus(money(input.amount));
    if (newPaid.gt(money(rec.netPayable))) throw Conflict('SALARY_OVERPAYMENT', 'Payment exceeds net payable');
    const sp = await tx.salaryPayment.create({ data: { salaryRecordId, amount: input.amount, paidAt: new Date(input.paidAt), method: input.method, reference: input.reference, paidById: req.user!.id } });
    const updated = await tx.salaryRecord.update({
      where: { id: salaryRecordId },
      data: { amountPaid: toMoneyString(newPaid), status: salaryStatus(rec.netPayable.toString(), toMoneyString(newPaid)) },
    });
    await audit(tx, req, 'PAY', 'salary_record', rec.id, { amountPaid: rec.amountPaid }, { amountPaid: updated.amountPaid });
    return { ...updated, salaryPaymentId: sp.id, outstanding: toMoneyString(money(updated.netPayable).minus(newPaid)) }; // Fix 07: id for the receipt photo
  });
}
