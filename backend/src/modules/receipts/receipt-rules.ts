/** Fix 07 — PURE checks for uploaded receipt files (unit-tested). The file content decides, not the name. */
export const RECEIPT_TYPES = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'application/pdf': 'pdf' } as const;
export type ReceiptMime = keyof typeof RECEIPT_TYPES;

export function sniffMime(b: Buffer): ReceiptMime | null {
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return 'image/jpeg';
  if (b.length >= 8 && b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (b.length >= 12 && b.subarray(0, 4).toString('ascii') === 'RIFF' && b.subarray(8, 12).toString('ascii') === 'WEBP') return 'image/webp';
  if (b.length >= 5 && b.subarray(0, 5).toString('ascii') === '%PDF-') return 'application/pdf';
  return null;
}

/** receipts/2026/11/<uuid>.jpg */
export function storageKeyFor(id: string, mime: ReceiptMime, at: Date): string {
  const ym = new Date(at.getTime() + 3 * 3600_000).toISOString().slice(0, 7).replace('-', '/');
  return `receipts/${ym}/${id}.${RECEIPT_TYPES[mime]}`;
}

/** Who may add photos: the person who recorded the entry, or anyone with the owner's write/approve right. */
export function mayAttach(o: { recordedById: string | null; userId: string; canManage: boolean }): boolean {
  return o.canManage || (o.recordedById !== null && o.recordedById === o.userId);
}
