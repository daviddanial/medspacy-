import { PrismaClient, Prisma } from '@prisma/client';

export const prisma = new PrismaClient({
  log: process.env.NODE_ENV === 'development' ? ['warn', 'error'] : ['error'],
});

export type Tx = Prisma.TransactionClient;

/** Financial writes run SERIALIZABLE and retry on serialization failure (40001). */
export async function financialTx<T>(fn: (tx: Tx) => Promise<T>, retries = 3): Promise<T> {
  for (let attempt = 1; ; attempt++) {
    try {
      return await prisma.$transaction(fn, { isolationLevel: Prisma.TransactionIsolationLevel.Serializable });
    } catch (e) {
      const code = (e as { code?: string }).code;
      if (attempt < retries && (code === 'P2034' || code === '40001')) continue;
      throw e;
    }
  }
}
