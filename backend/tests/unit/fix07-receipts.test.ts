import { describe, expect, it } from 'vitest';
import { mayAttach, sniffMime, storageKeyFor } from '../../src/modules/receipts/receipt-rules.js';

describe('Fix 07 — receipt files', () => {
  it('the file content decides the type, not the name', () => {
    expect(sniffMime(Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2]))).toBe('image/jpeg');
    expect(sniffMime(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0]))).toBe('image/png');
    expect(sniffMime(Buffer.concat([Buffer.from('RIFF'), Buffer.alloc(4), Buffer.from('WEBPVP8 ')]))).toBe('image/webp');
    expect(sniffMime(Buffer.from('%PDF-1.7\n'))).toBe('application/pdf');
    expect(sniffMime(Buffer.from('<html>'))).toBeNull();
    expect(sniffMime(Buffer.from('MZ\x90\x00'))).toBeNull();
  });
  it('storage keys are per Addis month, with the right extension', () => {
    expect(storageKeyFor('abc', 'image/jpeg', new Date('2026-11-30T22:30:00Z'))).toBe('receipts/2026/12/abc.jpg'); // 01:30 on Dec 1 in Addis
    expect(storageKeyFor('abc', 'application/pdf', new Date('2026-11-22T08:00:00Z'))).toBe('receipts/2026/11/abc.pdf');
  });
  it('who may add photos', () => {
    expect(mayAttach({ recordedById: 'u1', userId: 'u1', canManage: false })).toBe(true);
    expect(mayAttach({ recordedById: 'u1', userId: 'u2', canManage: false })).toBe(false);
    expect(mayAttach({ recordedById: 'u1', userId: 'u2', canManage: true })).toBe(true);
  });
});
