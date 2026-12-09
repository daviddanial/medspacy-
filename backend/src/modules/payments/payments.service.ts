import type { Request } from 'express';
import { financialTx } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { BadRequest, Conflict, NotFound } from '../../lib/errors.js';
import { money, toMoneyString } from '../../lib/money.js';
import { assertJobAccess } from '../../middleware/rbac.js';

export interface RecordPaymentInput {
  jobId?: string;
  appointmentId?: string;
  type: 'ADVANCE' | 'PARTIAL' | 'FINAL';
  method: 'CASH' | 'TELEBIRR' | 'CBE_BIRR' | 'BANK_TRANSFER' | 'CHEQUE' | 'M_PESA' | 'OTHER';
  amount: string; // decimal string
  transactionRef?: string;
  receivedAt: string;
  notes?: string;
  operationId: string;
}

/**
 * Records customer cash. Payments are immutable; a mistake is fixed with reversePayment().
 * Over-payment is blocked unless explicitly allowed (it would otherwise hide as negative balance).
 */
export async function recordPayment(req: Request, input: RecordPaymentInput) {
  if (!input.jobId && !input.appointmentId) throw BadRequest('TARGET_REQUIRED', 'jobId or appointmentId is required');
  if (money(input.amount).lte(0)) throw BadRequest('INVALID_AMOUNT', 'Amount must be positive');
  if (input.method !== 'CASH' && !input.transactionRef) throw BadRequest('REF_REQUIRED', 'Transaction reference is required for non-cash payments');
  if (input.jobId) await assertJobAccess(req.user!, input.jobId);

  return financialTx(async (tx) => {
    let customerId: string;
    let total = money(0);
    let jobId = input.jobId ?? null;

    if (input.jobId) {
      const job = await tx.movingJob.findUnique({ where: { id: input.jobId } });
      if (!job) throw NotFound('Job');
      if (job.status === 'CANCELLED') throw Conflict('JOB_CANCELLED', 'Cannot take payment on a cancelled job');
      customerId = job.customerId;
      total = money(job.agreedPrice).plus(money(job.priceAdjustmentsTotal));
    } else {
      const appt = await tx.appointment.findUnique({ where: { id: input.appointmentId! }, include: { job: true } });
      if (!appt) throw NotFound('Appointment');
      customerId = appt.customerId;
      total = money(appt.estimatedPrice);
      jobId = appt.job?.id ?? null; // already converted -> attach to job directly
    }

    const [paid] = await tx.$queryRaw<{ paid: string }[]>`
      SELECT COALESCE(SUM(CASE WHEN type = 'REFUND' THEN -amount ELSE amount END), 0)::text AS paid
      FROM payments WHERE status = 'APPROVED'
        AND (job_id = ${jobId}::uuid OR appointment_id = ${input.appointmentId ?? null}::uuid)`;
    const after = money(paid?.paid ?? 0).plus(money(input.amount));
    if (after.gt(total)) {
      throw Conflict('OVERPAYMENT', `Payment exceeds balance. Outstanding is ${toMoneyString(total.minus(money(paid?.paid ?? 0)))} ETB`);
    }

    // Fix 07: "Full payment" means the job is paid in full after this payment.
    if (input.type === 'FINAL' && after.lt(total)) {
      throw BadRequest('FINAL_NOT_FULL', `A full payment must clear the balance. Outstanding is ${toMoneyString(total.minus(money(paid?.paid ?? 0)))} ETB — use Partial for less`);
    }

    const payment = await tx.payment.create({
      data: {
        customerId, jobId, appointmentId: input.appointmentId ?? null,
        type: input.type, method: input.method, amount: input.amount,
        transactionRef: input.transactionRef, receivedAt: new Date(input.receivedAt),
        receivedById: req.user!.id, notes: input.notes, operationId: input.operationId,
      },
    });
    await audit(tx, req, 'CREATE', 'payment', payment.id, null, payment);
    return { payment, balance: { total: toMoneyString(total), paid: toMoneyString(after), outstanding: toMoneyString(total.minus(after)) } };
  });
}

/** Reversal: original becomes VOIDED, a REFUND-typed mirror row keeps the audit trail. */
export async function reversePayment(req: Request, paymentId: string, reason: string) {
  return financialTx(async (tx) => {
    const p = await tx.payment.findUnique({ where: { id: paymentId } });
    if (!p) throw NotFound('Payment');
    if (p.status !== 'APPROVED') throw Conflict('NOT_REVERSIBLE', 'Only approved payments can be reversed');
    await tx.payment.update({ where: { id: p.id }, data: { status: 'VOIDED' } });
    const rev = await tx.payment.create({
      data: {
        customerId: p.customerId, jobId: p.jobId, appointmentId: p.appointmentId,
        type: 'REFUND', method: p.method, amount: p.amount, receivedAt: new Date(),
        receivedById: req.user!.id, status: 'VOIDED', reversalOfId: p.id, notes: `Reversal: ${reason}`,
      },
    });
    await audit(tx, req, 'REVERSE', 'payment', p.id, p, { reversalId: rev.id, reason });
    return rev;
  });
}
