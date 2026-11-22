import type { Request } from 'express';
import type { Tx } from './prisma.js';

/** Write in the SAME transaction as the change. */
export async function audit(
  tx: Tx,
  req: Pick<Request, 'user' | 'ip' | 'headers' | 'requestId'> | null,
  action: string,
  entityType: string,
  entityId: string | null,
  before?: unknown,
  after?: unknown,
) {
  await tx.auditLog.create({
    data: {
      actorId: req?.user?.id ?? null,
      actorRole: req?.user?.role ?? 'SYSTEM',
      action, entityType, entityId,
      before: (before ?? undefined) as object | undefined,
      after: (after ?? undefined) as object | undefined,
      ip: req?.ip ?? null,
      userAgent: (req?.headers?.['user-agent'] as string | undefined) ?? null,
      requestId: req?.requestId ?? null,
    },
  });
}
