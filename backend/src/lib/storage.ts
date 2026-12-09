/**
 * Fix 07 — file storage for receipt photos. `local` writes under STORAGE_LOCAL_DIR (back it up with
 * the database; infra/backup.sh already archives /uploads). For S3, implement the same three
 * functions with the AWS SDK and switch STORAGE_DRIVER=s3.
 */
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';

const root = () => path.resolve(process.env.STORAGE_LOCAL_DIR ?? './uploads');

function safePath(key: string) {
  const p = path.resolve(root(), key);
  if (!p.startsWith(root() + path.sep)) throw new Error('Invalid storage key');
  return p;
}

export async function putObject(key: string, bytes: Buffer): Promise<void> {
  const p = safePath(key);
  await mkdir(path.dirname(p), { recursive: true });
  await writeFile(p, bytes, { flag: 'wx' }); // never overwrite
}

export async function getObject(key: string): Promise<Buffer> {
  return readFile(safePath(key));
}
