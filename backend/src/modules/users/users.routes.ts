import { Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma.js';
import { audit } from '../../lib/audit.js';
import { BadRequest, Conflict, NotFound } from '../../lib/errors.js';
import { requirePermission } from '../../middleware/rbac.js';
import { P } from '../../middleware/permissions.js';
import { validate } from '../../middleware/validate.js';
import { hashPassword } from '../auth/auth.service.js';

export const usersRouter = Router();
usersRouter.use(requirePermission(P.USERS_MANAGE));

const RoleCode = z.enum(['ADMIN', 'SUPERVISOR', 'DRIVER', 'PACKER', 'ACCOUNTANT', 'DISPATCHER']);
const Uuid = z.string().uuid();

const CreateUser = z.object({
  username: z.string().min(3).max(50).regex(/^[a-zA-Z0-9._-]+$/),
  fullName: z.string().min(2).max(160),
  phone: z.string().min(7).max(20),
  password: z.string().min(12).max(128),
  roleCode: RoleCode,
});

const UpdateUser = z.object({
  fullName: z.string().min(2).max(160).optional(),
  phone: z.string().min(7).max(20).optional(),
  roleCode: RoleCode.optional(),
  isActive: z.boolean().optional(),
  password: z.string().min(12).max(128).optional(),
});

function employeeRole(roleCode: z.infer<typeof RoleCode>): 'SUPERVISOR' | 'DRIVER' | 'PACKER' | null {
  if (roleCode === 'DRIVER') return 'DRIVER';
  if (roleCode === 'PACKER') return 'PACKER';
  if (roleCode === 'SUPERVISOR') return 'SUPERVISOR';
  return null;
}

usersRouter.get('/', async (_req, res, next) => {
  try {
    const users = await prisma.user.findMany({
      where: { deletedAt: null },
      include: { role: true, employee: true },
      orderBy: { createdAt: 'asc' },
    });
    res.json(users.map((u) => ({
      id: u.id,
      username: u.username,
      fullName: u.employee?.fullName ?? u.username,
      phone: u.phone,
      roleCode: u.role.code,
      isActive: u.status === 'ACTIVE',
      employeeId: u.employee?.id ?? null,
      lastLoginAt: u.lastLoginAt,
      createdAt: u.createdAt,
    })));
  } catch (e) { next(e); }
});

usersRouter.get('/roles', async (_req, res, next) => {
  try {
    const roles = await prisma.role.findMany({ orderBy: { code: 'asc' } });
    res.json(roles.map((r) => ({ code: r.code, name: r.name })));
  } catch (e) { next(e); }
});

usersRouter.post('/', validate({ body: CreateUser }), async (req, res, next) => {
  try {
    const b = req.body as z.infer<typeof CreateUser>;
    const role = await prisma.role.findUnique({ where: { code: b.roleCode } });
    if (!role) throw BadRequest('UNKNOWN_ROLE', 'Unknown role');
    const duplicate = await prisma.user.findFirst({
      where: { OR: [{ username: b.username }, { phone: b.phone }] },
      select: { username: true, phone: true },
    });
    if (duplicate) throw Conflict('DUPLICATE_USER', 'Username or phone is already registered');

    const created = await prisma.$transaction(async (tx) => {
      const user = await tx.user.create({
        data: {
          username: b.username,
          phone: b.phone,
          passwordHash: await hashPassword(b.password),
          roleId: role.id,
          status: 'ACTIVE',
          mustChangePassword: true,
        },
      });
      const er = employeeRole(b.roleCode);
      if (er) {
        await tx.employee.create({
          data: {
            userId: user.id,
            fullName: b.fullName,
            phone: b.phone,
            primaryRole: er,
            employmentType: 'PERMANENT',
            isActive: true,
          },
        });
      }
      await audit(tx, req, 'CREATE', 'user', user.id, null, { username: b.username, roleCode: b.roleCode });
      return user;
    });
    res.status(201).json({ id: created.id, username: created.username });
  } catch (e) { next(e); }
});

usersRouter.patch('/:id', validate({ params: z.object({ id: Uuid }), body: UpdateUser }), async (req, res, next) => {
  try {
    const b = req.body as z.infer<typeof UpdateUser>;
    const current = await prisma.user.findUnique({ where: { id: req.params.id }, include: { employee: true } });
    if (!current || current.deletedAt) throw NotFound('User');
    if (current.id === req.user!.id && b.isActive === false) throw BadRequest('SELF_DEACTIVATE', 'You cannot deactivate your own account');

    let roleId: string | undefined;
    if (b.roleCode) {
      const role = await prisma.role.findUnique({ where: { code: b.roleCode } });
      if (!role) throw BadRequest('UNKNOWN_ROLE', 'Unknown role');
      roleId = role.id;
    }

    await prisma.$transaction(async (tx) => {
      await tx.user.update({
        where: { id: current.id },
        data: {
          ...(roleId ? { roleId } : {}),
          ...(b.isActive === undefined ? {} : { status: b.isActive ? 'ACTIVE' : 'DEACTIVATED' }),
          ...(b.password ? { passwordHash: await hashPassword(b.password), mustChangePassword: true } : {}),
        },
      });
      if (current.employee && (b.fullName || b.phone)) {
        await tx.employee.update({
          where: { id: current.employee.id },
          data: { ...(b.fullName ? { fullName: b.fullName } : {}), ...(b.phone ? { phone: b.phone } : {}) },
        });
      }
      if (b.phone) await tx.user.update({ where: { id: current.id }, data: { phone: b.phone } });
      await audit(tx, req, 'UPDATE', 'user', current.id, null, { roleCode: b.roleCode, isActive: b.isActive, passwordReset: !!b.password });
    });
    res.status(204).end();
  } catch (e) { next(e); }
});
