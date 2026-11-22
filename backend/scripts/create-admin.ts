/**
 * One-time secure bootstrap of the first administrator.
 *   docker compose exec api node dist/scripts/create-admin.js
 * Prompts for a password (not echoed to logs, never in env/compose files). Refuses if an admin exists.
 */
import { createInterface } from 'node:readline/promises';
import { stdin, stdout } from 'node:process';
import { PrismaClient } from '@prisma/client';
import argon2 from 'argon2';

const prisma = new PrismaClient();

async function main() {
  if (await prisma.user.count({ where: { role: { code: 'ADMIN' } } })) {
    console.error('An administrator already exists. Use the app to create more users.');
    process.exit(1);
  }
  const rl = createInterface({ input: stdin, output: stdout });
  const username = process.env.BOOTSTRAP_ADMIN_USERNAME || (await rl.question('Admin username: '));
  const fullName = await rl.question('Full name: ');
  const phone = process.env.BOOTSTRAP_ADMIN_PHONE || (await rl.question('Phone (+2519...): '));
  const password = await rl.question('Password (min 12 chars): ');
  rl.close();
  if (password.length < 12) throw new Error('Password too short');

  const role = await prisma.role.findUniqueOrThrow({ where: { code: 'ADMIN' } });
  await prisma.$transaction(async (tx) => {
    const user = await tx.user.create({ data: { username, phone, passwordHash: await argon2.hash(password, { type: argon2.argon2id }), roleId: role.id, mustChangePassword: false } });
    await tx.employee.create({ data: { userId: user.id, fullName, phone, primaryRole: 'SUPERVISOR' } });
    await tx.auditLog.create({ data: { actorId: user.id, actorRole: 'SYSTEM', action: 'BOOTSTRAP_ADMIN', entityType: 'user', entityId: user.id } });
  });
  console.log(`Administrator "${username}" created.`);
}

main().finally(() => prisma.$disconnect());
