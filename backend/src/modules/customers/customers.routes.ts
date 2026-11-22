import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma.js';
import { validate } from '../../middleware/validate.js';
import { requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { audit } from '../../lib/audit.js';
import { Conflict } from '../../lib/errors.js';

export const customersRouter = Router();

/** Ethiopian mobile numbers normalised to E.164: 09XXXXXXXX / 07XXXXXXXX / 2519... -> +2519... */
export const EthPhone = z.string().transform((s, ctx) => {
  const d = s.replace(/[\s-]/g, '');
  const m = d.match(/^(?:\+?251|0)?([79]\d{8})$/);
  if (!m) { ctx.addIssue({ code: z.ZodIssueCode.custom, message: 'Invalid Ethiopian phone number' }); return z.NEVER; }
  return `+251${m[1]}`;
});

customersRouter.post('/', requirePermission(P.CUSTOMERS_WRITE),
  validate({ body: z.object({
    fullName: z.string().min(2).max(200), contactPerson: z.string().max(200).optional(), primaryPhone: EthPhone, alternativePhone: EthPhone.optional(),
    email: z.string().email().optional(), customerType: z.enum(['RESIDENTIAL', 'OFFICE']), tinNumber: z.string().regex(/^\d{10}$/).optional(),
    leadSource: z.enum(['PHONE_CALL', 'WALK_IN', 'REFERRAL', 'REPEAT_CUSTOMER', 'TELEGRAM', 'FACEBOOK', 'TIKTOK', 'INSTAGRAM', 'WEBSITE', 'BROKER', 'OTHER']).default('PHONE_CALL'),
    notes: z.string().max(2000).optional(), allowDuplicatePhone: z.boolean().default(false),
  }) }),
  async (req, res, next) => {
    try {
      const { allowDuplicatePhone, ...data } = req.body;
      const dup = await prisma.customer.findFirst({ where: { primaryPhone: data.primaryPhone, deletedAt: null } });
      if (dup && !allowDuplicatePhone) throw Conflict('DUPLICATE_CUSTOMER', `Phone already registered to ${dup.fullName} (${dup.code})`, { customerId: dup.id });
      const c = await prisma.$transaction(async (tx) => {
        const created = await tx.customer.create({ data });
        await audit(tx, req, 'CREATE', 'customer', created.id, null, created);
        return created;
      });
      res.status(201).json(c);
    } catch (e) { next(e); }
  });

customersRouter.get('/', requirePermission(P.CUSTOMERS_READ_ALL), validate({ query: z.object({ q: z.string().max(100).optional() }) }), async (req, res, next) => {
  try {
    const q = (req.query as { q?: string }).q;
    res.json(await prisma.customer.findMany({
      where: { deletedAt: null, ...(q && { OR: [{ fullName: { contains: q, mode: 'insensitive' } }, { primaryPhone: { contains: q.replace(/^0/, '') } }, { code: { equals: q.toUpperCase() } }] }) },
      orderBy: { createdAt: 'desc' }, take: 50,
    }));
  } catch (e) { next(e); }
});
