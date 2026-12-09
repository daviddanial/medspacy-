import { Router, type NextFunction, type Request, type Response } from 'express';
import multer from 'multer';
import { createHash, randomUUID } from 'node:crypto';
import { z } from 'zod';
import { prisma } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { AppError, NotFound } from '../../lib/errors.js';
import { getObject, putObject } from '../../lib/storage.js';
import { validate } from '../../middleware/validate.js';
import { can } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { mayAttach, sniffMime, storageKeyFor } from './receipt-rules.js';

/**
 * Fix 07 — receipt photos / bank-transfer screenshots for income (payments), expenses and salary
 * payments. Upload AFTER the entry is saved: POST /receipts (multipart: file, ownerType, ownerId).
 */
export const receiptsRouter = Router();
const OwnerType = z.enum(['PAYMENT', 'EXPENSE', 'SALARY_PAYMENT']);
type OwnerType = z.infer<typeof OwnerType>;
const maxBytes = () => Number(process.env.MAX_UPLOAD_MB ?? 10) * 1024 * 1024;
const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: maxBytes(), files: 1 } });

/** Loads the owner and answers "may this user add / see photos of it?" */
async function access(req: Request, ownerType: OwnerType, ownerId: string): Promise<{ write: boolean; read: boolean }> {
  const u = req.user!;
  const financeReader = can(u, P.FINANCE_REPORTS_READ);
  let recordedById: string | null = null, canManage = false;
  if (ownerType === 'PAYMENT') {
    const p = await prisma.payment.findUnique({ where: { id: ownerId }, select: { receivedById: true } });
    if (!p) throw NotFound('Payment');
    recordedById = p.receivedById; canManage = can(u, P.PAYMENTS_REVERSE) || (can(u, P.PAYMENTS_RECORD) && financeReader);
  } else if (ownerType === 'EXPENSE') {
    const e = await prisma.expense.findUnique({ where: { id: ownerId }, select: { recordedById: true } });
    if (!e) throw NotFound('Expense');
    recordedById = e.recordedById; canManage = can(u, P.EXPENSES_APPROVE);
  } else {
    const s = await prisma.salaryPayment.findUnique({ where: { id: ownerId }, select: { paidById: true } });
    if (!s) throw NotFound('Salary payment');
    recordedById = s.paidById; canManage = can(u, P.SALARIES_WRITE);
  }
  const write = mayAttach({ recordedById, userId: u.id, canManage });
  return { write, read: write || financeReader };
}

const view = (r: { id: string; mimeType: string; sizeBytes: number; createdAt: Date; uploadedById: string }) => ({
  id: r.id, mimeType: r.mimeType, sizeBytes: r.sizeBytes, createdAt: r.createdAt, uploadedById: r.uploadedById, url: `/api/v1/receipts/${r.id}/file`,
});

function single(req: Request, res: Response, next: NextFunction) {
  upload.single('file')(req, res, (err: unknown) => {
    if (err instanceof multer.MulterError && err.code === 'LIMIT_FILE_SIZE') return next(new AppError(413, 'FILE_TOO_LARGE', `The photo is larger than ${process.env.MAX_UPLOAD_MB ?? 10} MB`));
    if (err) return next(err);
    next();
  });
}

receiptsRouter.post('/', single, async (req, res, next) => {
  try {
    const parsed = z.object({ ownerType: OwnerType, ownerId: z.string().uuid() }).safeParse(req.body);
    if (!parsed.success) throw new AppError(422, 'VALIDATION_FAILED', 'ownerType and ownerId are required');
    const { ownerType, ownerId } = parsed.data;
    const file = req.file;
    if (!file || file.size === 0) throw new AppError(422, 'FILE_REQUIRED', 'Attach a photo or PDF');
    const mime = sniffMime(file.buffer);
    if (!mime) throw new AppError(415, 'UNSUPPORTED_FILE', 'Only photos (JPG, PNG, WebP) or PDF');
    if (!(await access(req, ownerType, ownerId)).write) throw new AppError(403, 'FORBIDDEN', 'You cannot add photos to this entry');
    const sha256 = createHash('sha256').update(file.buffer).digest('hex');
    const same = await prisma.receiptImage.findFirst({ where: { ownerType, ownerId, sha256, removedAt: null } });
    if (same) return res.status(200).json(view(same)); // the same photo twice (retry / double tap)
    const id = randomUUID();
    const storageKey = storageKeyFor(id, mime, new Date());
    await putObject(storageKey, file.buffer);
    const row = await prisma.$transaction(async (tx) => {
      const r = await tx.receiptImage.create({ data: { id, ownerType, ownerId, storageKey, mimeType: mime, sizeBytes: file.size, sha256, uploadedById: req.user!.id } });
      await audit(tx, req, 'ATTACH_RECEIPT', ownerType.toLowerCase(), ownerId, null, { receiptId: id, sha256 });
      return r;
    });
    res.status(201).json(view(row));
  } catch (e) { next(e); }
});

receiptsRouter.get('/', validate({ query: z.object({ ownerType: OwnerType, ownerId: z.string().uuid() }) }), async (req, res, next) => {
  try {
    const { ownerType, ownerId } = req.query as unknown as { ownerType: OwnerType; ownerId: string };
    if (!(await access(req, ownerType, ownerId)).read) throw new AppError(403, 'FORBIDDEN', 'Not allowed');
    const rows = await prisma.receiptImage.findMany({ where: { ownerType, ownerId, removedAt: null }, orderBy: { createdAt: 'asc' } });
    res.json(rows.map(view));
  } catch (e) { next(e); }
});

receiptsRouter.get('/:id/file', validate({ params: z.object({ id: z.string().uuid() }) }), async (req, res, next) => {
  try {
    const r = await prisma.receiptImage.findUnique({ where: { id: req.params.id } });
    if (!r || r.removedAt) throw NotFound('Receipt');
    if (!(await access(req, r.ownerType, r.ownerId)).read) throw new AppError(403, 'FORBIDDEN', 'Not allowed');
    res.setHeader('Content-Type', r.mimeType);
    res.setHeader('Cache-Control', 'private, max-age=86400');
    res.send(await getObject(r.storageKey));
  } catch (e) { next(e); }
});

/** Hide a wrong photo: the uploader within 24 h, or a manager. The file stays for the audit trail. */
receiptsRouter.post('/:id/remove', validate({ params: z.object({ id: z.string().uuid() }) }), async (req, res, next) => {
  try {
    const r = await prisma.receiptImage.findUnique({ where: { id: req.params.id } });
    if (!r || r.removedAt) throw NotFound('Receipt');
    const own = r.uploadedById === req.user!.id && Date.now() - r.createdAt.getTime() < 24 * 3600_000;
    const manager = r.ownerType === 'PAYMENT' ? can(req.user!, P.PAYMENTS_REVERSE) : r.ownerType === 'EXPENSE' ? can(req.user!, P.EXPENSES_APPROVE) : can(req.user!, P.SALARIES_WRITE);
    if (!own && !manager) throw new AppError(403, 'FORBIDDEN', 'Only the uploader (within 24 hours) or a manager can remove a photo');
    await prisma.$transaction(async (tx) => {
      await tx.receiptImage.update({ where: { id: r.id }, data: { removedAt: new Date(), removedById: req.user!.id } });
      await audit(tx, req, 'REMOVE_RECEIPT', r.ownerType.toLowerCase(), r.ownerId, { receiptId: r.id }, null);
    });
    res.status(204).end();
  } catch (e) { next(e); }
});
