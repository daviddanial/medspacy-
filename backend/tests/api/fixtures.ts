import jwt from 'jsonwebtoken';
import { randomUUID } from 'node:crypto';
import { PrismaClient, type RoleCode, type AssignmentRole } from '@prisma/client';

const prisma = new PrismaClient();
const sign = (sub: string, role: string) => jwt.sign({ sub, role }, process.env.JWT_ACCESS_SECRET!, { algorithm: 'HS256', expiresIn: '10m' });

export interface TestWorld {
  tokens: Record<'admin' | 'supervisor' | 'driver' | 'driver2' | 'packer', string>;
  employees: Record<'supervisor' | 'driver' | 'driver2' | 'packer', string>;
  customerId: string;
  vehicleId: string;
  jobs: { driversJob: string; otherDriversJob: string };
  sessions: { otherDriver: string };
  categories: Record<string, string>;
}

async function makeUser(role: RoleCode, field: AssignmentRole, tag: string) {
  const r = await prisma.role.findUniqueOrThrow({ where: { code: role } });
  const u = await prisma.user.create({ data: { username: `${tag}_${randomUUID().slice(0, 8)}`, passwordHash: 'not-used', roleId: r.id, mustChangePassword: false } });
  const e = await prisma.employee.create({ data: { code: `T-${randomUUID().slice(0, 8)}`, userId: u.id, fullName: `Test ${tag}`, phone: '+251911000000', primaryRole: field } });
  return { userId: u.id, employeeId: e.id, token: sign(u.id, role) };
}

/** Builds an isolated world per test run (random names, far-future time window). Requires seeded roles/categories. */
export async function seedTestWorld(): Promise<TestWorld> {
  const admin = await makeUser('ADMIN', 'SUPERVISOR', 'admin');
  const sup = await makeUser('SUPERVISOR', 'SUPERVISOR', 'sup');
  const drv = await makeUser('DRIVER', 'DRIVER', 'drv');
  const drv2 = await makeUser('DRIVER', 'DRIVER', 'drv2');
  const pk = await makeUser('PACKER', 'PACKER', 'pk');

  const customer = await prisma.customer.create({ data: { code: `TC-${randomUUID().slice(0, 8)}`, fullName: 'Test Customer', primaryPhone: '+251911111111', customerType: 'RESIDENTIAL' } });
  const [a, b] = await Promise.all([prisma.location.create({ data: { addressText: 'Bole' } }), prisma.location.create({ data: { addressText: 'Piassa' } })]);
  const vehicle = await prisma.vehicle.create({ data: { registrationNumber: `T-${randomUUID().slice(0, 8)}`, name: 'Test truck', type: 'ISUZU_FSR' } });

  const start = new Date(Date.UTC(2031, 0, 1) + Math.floor(Math.random() * 1000) * 86400_000);
  const end = new Date(start.getTime() + 6 * 3600_000);
  const mkJob = async (employeeId: string) => {
    const j = await prisma.movingJob.create({ data: { number: `TJ-${randomUUID().slice(0, 8)}`, customerId: customer.id, scheduledStart: start, scheduledEnd: end, pickupLocationId: a.id, destinationLocationId: b.id, agreedPrice: '20000', status: 'ASSIGNED', createdById: admin.userId } });
    await prisma.jobAssignment.create({ data: { jobId: j.id, employeeId, role: 'DRIVER', windowStart: start, windowEnd: end, assignedById: admin.userId } });
    return j.id;
  };
  const driversJob = await mkJob(drv.employeeId);
  const otherDriversJob = await mkJob(drv2.employeeId);
  const session = await prisma.gpsTrackingSession.create({ data: { driverId: drv2.employeeId, jobId: otherDriversJob, source: 'PHONE', startedAt: new Date(), consentAt: new Date() } });
  const cats = await prisma.expenseCategory.findMany();

  return {
    tokens: { admin: admin.token, supervisor: sup.token, driver: drv.token, driver2: drv2.token, packer: pk.token },
    employees: { supervisor: sup.employeeId, driver: drv.employeeId, driver2: drv2.employeeId, packer: pk.employeeId },
    customerId: customer.id, vehicleId: vehicle.id,
    jobs: { driversJob, otherDriversJob },
    sessions: { otherDriver: session.id },
    categories: Object.fromEntries(cats.map((c) => [c.code, c.id])),
  };
}
