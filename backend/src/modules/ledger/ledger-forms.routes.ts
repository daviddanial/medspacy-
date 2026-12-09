/**
 * Fix 07 — what the ledger "+ Income" / "+ Expense" screens need (v1.6 opened /ledger/new and
 * /expenses/monthly, which did not exist → "Not found").
 */
import { Router } from 'express';
import { z } from 'zod';
import { Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma.js';
import { addisDayRange } from '../../lib/business-time.js';
import { money, toMoneyString } from '../../lib/money.js';
import { validate } from '../../middleware/validate.js';
import { can, jobScopeWhere, requireAnyPermission, requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { createSalaryRecord, paySalary } from '../salaries/salaries.service.js';
import { DRIVER_VEHICLE_CODES, driverVehicleIds } from '../expenses/expenses.service.js';

export const ledgerFormsRouter = Router();
export const PAYMENT_METHODS = ['CASH', 'TELEBIRR', 'CBE_BIRR', 'BANK_TRANSFER', 'CHEQUE', 'M_PESA', 'OTHER'] as const;

/** GET /ledger/form-options — categories (with scope), trucks, salaried staff, today's jobs, rights. */
ledgerFormsRouter.get('/form-options', requireAnyPermission(P.EXPENSES_RECORD_ANY, P.EXPENSES_RECORD_JOB, P.EXPENSES_RECORD_VEHICLE, P.PAYMENTS_RECORD, P.SALARIES_WRITE), async (req, res, next) => {
  try {
    const u = req.user!;
    const canExpense = can(u, P.EXPENSES_RECORD_ANY) || can(u, P.EXPENSES_RECORD_JOB);
    // Fix 09: drivers record fuel / oil / repair for their own truck
    const vehicleOnly = !can(u, P.EXPENSES_RECORD_ANY) && can(u, P.EXPENSES_RECORD_VEHICLE);
    const myTrucks = vehicleOnly ? await driverVehicleIds(u.employeeId) : null;
    const now = new Date(Date.now() + 3 * 3600_000);
    const { start, end } = addisDayRange({ year: now.getUTCFullYear(), month: now.getUTCMonth() + 1, day: now.getUTCDate() });
    const [categories, vehicles, employees, jobs, workers] = await Promise.all([
      canExpense || vehicleOnly ? prisma.expenseCategory.findMany({ where: { isActive: true }, orderBy: { sortOrder: 'asc' } }) : [],
      prisma.vehicle.findMany({ where: { isActive: true, deletedAt: null, ...(myTrucks && !can(u, P.EXPENSES_RECORD_JOB) ? { id: { in: myTrucks } } : {}) }, select: { id: true, registrationNumber: true, name: true, currentOdometerKm: true }, orderBy: { name: 'asc' } }),
      can(u, P.SALARIES_WRITE)
        ? prisma.employee.findMany({ where: { isActive: true, deletedAt: null, employmentType: { not: 'CASUAL' } }, select: { id: true, fullName: true, primaryRole: true, monthlySalary: true }, orderBy: { fullName: 'asc' } })
        : [],
      canExpense
        ? prisma.movingJob.findMany({
            where: { AND: [jobScopeWhere(u), { deletedAt: null, status: { not: 'CANCELLED' }, scheduledStart: { lt: end }, OR: [{ scheduledEnd: { gte: new Date(start.getTime() - 2 * 86400_000) } }, { completedAt: null }] }] },
            select: { id: true, number: true, vehicleId: true, customer: { select: { fullName: true } },
              assignments: { where: { status: { notIn: ['DECLINED', 'REMOVED'] } }, select: { role: true, employee: { select: { id: true, fullName: true } } } } },
            orderBy: { scheduledStart: 'desc' }, take: 30,
          })
        : [],
      // people a daily line can be paid to (Labor / Packers / bonuses must name the person)
      can(u, P.EXPENSES_RECORD_ANY)
        ? prisma.employee.findMany({ where: { isActive: true, deletedAt: null }, select: { id: true, fullName: true, primaryRole: true, employmentType: true }, orderBy: { fullName: 'asc' } })
        : [],
    ]);
    res.json({
      categories: categories.filter((c) => can(u, P.EXPENSES_RECORD_ANY) || (can(u, P.EXPENSES_RECORD_JOB) && c.scope === 'DAILY') || (vehicleOnly && (DRIVER_VEHICLE_CODES as readonly string[]).includes(c.code) && c.code !== 'FUEL_MONTHLY')).map((c) => ({ id: c.id, code: c.code, nameEn: c.nameEn, nameAm: c.nameAm, scope: c.scope, kind: c.kind, requiresEmployee: c.requiresEmployee, requiresJob: c.requiresJob, requiresVehicle: c.requiresVehicle, sortOrder: c.sortOrder })),
      vehicles,
      employees: employees.map((e) => ({ id: e.id, fullName: e.fullName, role: e.primaryRole, monthlySalary: e.monthlySalary ? toMoneyString(money(e.monthlySalary.toString())) : null })),
      jobs: jobs.map((j) => ({ id: j.id, number: j.number, customer: j.customer.fullName, vehicleId: j.vehicleId,
        crew: j.assignments.map((a) => ({ id: a.employee.id, fullName: a.employee.fullName, role: a.role })) })),
      workers: workers.map((e) => ({ id: e.id, fullName: e.fullName, role: e.primaryRole, casual: e.employmentType === 'CASUAL' })),
      methods: PAYMENT_METHODS,
      can: {
        income: can(u, P.PAYMENTS_RECORD),
        dailyExpense: canExpense,
        monthlyExpense: can(u, P.EXPENSES_RECORD_ANY),
        salary: can(u, P.SALARIES_WRITE),
        vehicleExpense: vehicleOnly, // Fix 09: driver screen "Fuel · Engine oil · Repair"
        jobRequired: !can(u, P.EXPENSES_RECORD_ANY), // supervisors record on their own job only
      },
    });
  } catch (e) { next(e); }
});

/**
 * GET /ledger/payment-targets?q= — what an income can be for: a job (balance from the job's agreed
 * price) or a booking not yet turned into a job (advance against the estimate).
 */
ledgerFormsRouter.get('/payment-targets', requirePermission(P.PAYMENTS_RECORD), validate({ query: z.object({ q: z.string().trim().max(100).optional() }) }), async (req, res, next) => {
  try {
    const q = (req.query as { q?: string }).q?.trim();
    const like = q ? `%${q}%` : null;
    const jobs = await prisma.movingJob.findMany({
      where: {
        AND: [jobScopeWhere(req.user!), { deletedAt: null, status: { not: 'CANCELLED' } },
          ...(like ? [{ OR: [{ number: { contains: q!, mode: 'insensitive' as const } }, { customer: { fullName: { contains: q!, mode: 'insensitive' as const } } }, { customer: { primaryPhone: { contains: q!.replace(/^0/, '') } } }] }] : [])],
      },
      select: { id: true, number: true, status: true, scheduledStart: true, customer: { select: { fullName: true } } },
      orderBy: { scheduledStart: 'desc' }, take: 25,
    });
    const fin = jobs.length
      ? await prisma.$queryRaw<{ job_id: string; revenue: string; cash_received: string; outstanding: string }[]>(Prisma.sql`
          SELECT job_id::text, revenue::text, cash_received::text, outstanding::text FROM v_job_financials WHERE job_id IN (${Prisma.join(jobs.map((j) => Prisma.sql`${j.id}::uuid`))})`)
      : [];
    const byJob = new Map(fin.map((f) => [f.job_id, f]));
    const appts = await prisma.appointment.findMany({
      where: { deletedAt: null, status: { in: ['PENDING', 'CONFIRMED', 'RESCHEDULED'] }, job: null,
        ...(like ? { OR: [{ number: { contains: q!, mode: 'insensitive' as const } }, { customer: { fullName: { contains: q!, mode: 'insensitive' as const } } }] } : {}) },
      select: { id: true, number: true, status: true, scheduledStart: true, estimatedPrice: true, customer: { select: { fullName: true } }, payments: { where: { status: 'APPROVED' }, select: { amount: true, type: true } } },
      orderBy: { scheduledStart: 'asc' }, take: 15,
    });
    const targets = [
      ...jobs.map((j) => {
        const f = byJob.get(j.id);
        return { kind: 'JOB', id: j.id, number: j.number, customer: j.customer.fullName, status: j.status, date: j.scheduledStart,
          total: toMoneyString(money(f?.revenue ?? 0)), paid: toMoneyString(money(f?.cash_received ?? 0)), outstanding: toMoneyString(money(f?.outstanding ?? 0)) };
      }),
      ...appts.map((a) => {
        const paid = a.payments.reduce((s, p) => (p.type === 'REFUND' ? s.minus(money(p.amount.toString())) : s.plus(money(p.amount.toString()))), money(0));
        const total = money(a.estimatedPrice.toString());
        return { kind: 'APPOINTMENT', id: a.id, number: a.number, customer: a.customer.fullName, status: a.status, date: a.scheduledStart,
          total: toMoneyString(total), paid: toMoneyString(paid), outstanding: toMoneyString(total.minus(paid)) };
      }),
    ];
    // things that still owe money first, then the rest
    targets.sort((a, b) => Number(money(b.outstanding).gt(0)) - Number(money(a.outstanding).gt(0)));
    res.json(targets);
  } catch (e) { next(e); }
});

/**
 * POST /ledger/salary — the "Salary" line of the monthly expenses. Creates the salary record of the
 * month (PAYE + pension computed by the payroll rules) and, if paid now, the salary payment. Salary is
 * NOT stored as an expense row, so the P&L counts it exactly once (salaries line).
 */
ledgerFormsRouter.post('/salary', requirePermission(P.SALARIES_WRITE),
  validate({ body: z.object({
    employeeId: z.string().uuid(), periodYear: z.number().int().min(2000).max(2200), periodMonth: z.number().int().min(1).max(12),
    grossSalary: z.string().regex(/^\d+(\.\d{1,2})?$/), allowances: z.string().regex(/^\d+(\.\d{1,2})?$/).optional(),
    adjustmentReason: z.string().max(300).optional(),
    paidNow: z.object({ method: z.enum(['CASH', 'BANK_TRANSFER', 'TELEBIRR', 'CBE_BIRR', 'OTHER']), reference: z.string().max(100).optional(), paidAt: z.string().datetime() }).optional(),
  }) }),
  async (req, res, next) => {
    try {
      const b = req.body;
      const emp = await prisma.employee.findUnique({ where: { id: b.employeeId }, select: { primaryRole: true } });
      const rec = await createSalaryRecord(req, { employeeId: b.employeeId, periodYear: b.periodYear, periodMonth: b.periodMonth, position: emp?.primaryRole ?? 'STAFF', grossSalary: b.grossSalary, allowances: b.allowances, adjustmentReason: b.adjustmentReason });
      const paid = b.paidNow ? await paySalary(req, rec.id, { amount: rec.netPayable.toString(), paidAt: b.paidNow.paidAt, method: b.paidNow.method, reference: b.paidNow.reference }) : null;
      res.status(201).json({
        salaryRecordId: rec.id, grossSalary: toMoneyString(money(rec.grossSalary.toString())), incomeTax: toMoneyString(money(rec.incomeTax.toString())),
        pensionEmployee: toMoneyString(money(rec.pensionEmployee.toString())), netPayable: toMoneyString(money(rec.netPayable.toString())),
        salaryPaymentId: paid?.salaryPaymentId ?? null,
      });
    } catch (e) { next(e); }
  });
