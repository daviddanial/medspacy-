import ExcelJS from 'exceljs';
import PdfPrinter from 'pdfmake';
import type { TDocumentDefinitions, Content } from 'pdfmake/interfaces';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { getSetting } from '../settings/settings.service.js';
import { dualDate } from '../../lib/business-time.js';

/**
 * Amharic text in PDFs REQUIRES an Ethiopic font, and Noto Sans Ethiopic has NO Latin/digit glyphs.
 * pdfmake does not do per-glyph fallback, so every string is split into script runs (see `mixed()`):
 * Ethiopic runs use NotoEthiopic, everything else NotoSans. Both fonts are OFL and live in assets/fonts.
 */
const FONT_DIR = path.resolve('assets/fonts');
const printer = new PdfPrinter({
  NotoSans: {
    normal: path.join(FONT_DIR, 'NotoSans-Regular.ttf'),
    bold: path.join(FONT_DIR, 'NotoSans-Bold.ttf'),
    italics: path.join(FONT_DIR, 'NotoSans-Regular.ttf'),
    bolditalics: path.join(FONT_DIR, 'NotoSans-Bold.ttf'),
  },
  NotoEthiopic: {
    normal: path.join(FONT_DIR, 'NotoSansEthiopic-Regular.ttf'),
    bold: path.join(FONT_DIR, 'NotoSansEthiopic-Bold.ttf'),
    italics: path.join(FONT_DIR, 'NotoSansEthiopic-Regular.ttf'),
    bolditalics: path.join(FONT_DIR, 'NotoSansEthiopic-Bold.ttf'),
  },
});

export interface TabularReport {
  code: string;
  titleEn: string;
  titleAm: string;
  periodLabel: string;
  columns: { key: string; headerEn: string; headerAm: string; money?: boolean; width?: number }[];
  rows: Record<string, unknown>[];
  totals?: Record<string, string>;
  summary?: { labelEn: string; labelAm: string; value: string }[];
}

async function branding() {
  const name = await getSetting<string>('company.name');
  const logoKey = await getSetting<string>('company.logo_storage_key');
  let logo: Buffer | null = null;
  try { logo = await readFile(path.resolve(process.env.STORAGE_LOCAL_DIR ?? 'uploads', logoKey)); } catch { /* logo optional */ }
  return { name, logo };
}

/** Ethiopic block U+1200–U+139F, supplement/extended U+2D80–U+2DDF, U+AB00–U+AB2F. */
const ETHIOPIC = /[\u1200-\u139F\u2D80-\u2DDF\uAB00-\uAB2F]/;

/** Split a string into runs so each run is rendered with a font that actually has its glyphs. */
export function scriptRuns(text: string): { text: string; ethiopic: boolean }[] {
  const runs: { text: string; ethiopic: boolean }[] = [];
  for (const ch of text) {
    // Only whitespace sticks to the current run; punctuation/digits need NotoSans (Ethiopic font lacks them).
    const eth = ETHIOPIC.test(ch) ? true : /\s/.test(ch) && runs.length ? runs[runs.length - 1]!.ethiopic : false;
    const last = runs[runs.length - 1];
    if (last && last.ethiopic === eth) last.text += ch;
    else runs.push({ text: ch, ethiopic: eth });
  }
  return runs;
}

const mixed = (text: string, extra: Record<string, unknown> = {}): Content =>
  ({ ...extra, text: scriptRuns(text).map((r) => ({ text: r.text, font: r.ethiopic ? 'NotoEthiopic' : 'NotoSans' })) }) as Content;

const fmtMoney = (v: unknown) => Number(v ?? 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

export async function toExcel(r: TabularReport, locale: 'am' | 'en' = 'en'): Promise<Buffer> {
  const { name, logo } = await branding();
  const wb = new ExcelJS.Workbook();
  wb.creator = name;
  wb.created = new Date();
  const ws = wb.addWorksheet(r.code.slice(0, 31), { views: [{ state: 'frozen', ySplit: 5 }] });

  if (logo) ws.addImage(wb.addImage({ buffer: logo as unknown as ExcelJS.Buffer, extension: 'png' }), { tl: { col: 0, row: 0 }, ext: { width: 80, height: 80 } });
  ws.getCell('B1').value = name;
  ws.getCell('B1').font = { bold: true, size: 14 };
  ws.getCell('B2').value = locale === 'am' ? r.titleAm : r.titleEn;
  ws.getCell('B3').value = r.periodLabel;
  ws.getCell('B4').value = `Generated ${dualDate(new Date()).gregorian} (${dualDate(new Date()).ethiopian.formattedEn})`;

  const header = ws.getRow(5);
  r.columns.forEach((c, i) => {
    header.getCell(i + 1).value = locale === 'am' ? c.headerAm : c.headerEn;
    header.getCell(i + 1).font = { bold: true };
    header.getCell(i + 1).fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FFDCEBFA' } };
    ws.getColumn(i + 1).width = c.width ?? 18;
    if (c.money) ws.getColumn(i + 1).numFmt = '#,##0.00 "ETB"';
  });
  for (const row of r.rows) ws.addRow(r.columns.map((c) => (c.money ? Number(row[c.key] ?? 0) : row[c.key] ?? '')));
  if (r.totals) {
    const t = ws.addRow(r.columns.map((c, i) => (i === 0 ? (locale === 'am' ? 'ድምር' : 'TOTAL') : r.totals![c.key] != null ? Number(r.totals![c.key]) : '')));
    t.font = { bold: true };
  }
  ws.autoFilter = { from: { row: 5, column: 1 }, to: { row: 5, column: r.columns.length } };
  return Buffer.from(await wb.xlsx.writeBuffer());
}

export async function toPdf(r: TabularReport, locale: 'am' | 'en' = 'en'): Promise<Buffer> {
  const { name, logo } = await branding();
  const now = dualDate(new Date());
  const body: Content[][] = [
    r.columns.map((c) => mixed(locale === 'am' ? c.headerAm : c.headerEn, { bold: true, fillColor: '#DCEBFA' })),
    ...r.rows.map((row) => r.columns.map((c) => mixed(c.money ? fmtMoney(row[c.key]) : String(row[c.key] ?? ''), { alignment: c.money ? 'right' : 'left' }))),
  ];
  if (r.totals) body.push(r.columns.map((c, i) => mixed(i === 0 ? (locale === 'am' ? 'ድምር' : 'TOTAL') : r.totals![c.key] ? fmtMoney(r.totals![c.key]) : '', { bold: true, alignment: c.money ? 'right' : 'left' })));

  const doc: TDocumentDefinitions = {
    pageSize: 'A4',
    pageOrientation: r.columns.length > 6 ? 'landscape' : 'portrait',
    defaultStyle: { font: 'NotoSans', fontSize: 9 },
    header: (page, pages) => mixed(`${name} — ${page}/${pages}`, { alignment: 'right', margin: [20, 10, 20, 0], fontSize: 8, color: '#666' }),
    footer: mixed(`${now.gregorian} • ${now.ethiopian.formattedAm}`, { alignment: 'center', fontSize: 8, color: '#666' }),
    content: [
      {
        columns: [
          logo ? { image: `data:image/png;base64,${logo.toString('base64')}`, width: 60 } : { text: '' },
          { stack: [mixed(name, { fontSize: 16, bold: true }), mixed(locale === 'am' ? r.titleAm : r.titleEn, { fontSize: 12 }), mixed(r.periodLabel, { color: '#555' })], margin: [10, 0, 0, 0] },
        ],
      },
      ...(r.summary ? [{ margin: [0, 12, 0, 0] as [number, number, number, number], table: { widths: ['*', 'auto'], body: r.summary.map((x) => [mixed(locale === 'am' ? x.labelAm : x.labelEn), mixed(`${fmtMoney(x.value)} ${locale === 'am' ? 'ብር' : 'ETB'}`, { alignment: 'right', bold: true })]) }, layout: 'lightHorizontalLines' }] : []),
      { margin: [0, 12, 0, 0], table: { headerRows: 1, widths: r.columns.map(() => '*'), body }, layout: 'lightHorizontalLines' },
    ],
  };
  return new Promise((resolve, reject) => {
    const pdf = printer.createPdfKitDocument(doc);
    const chunks: Buffer[] = [];
    pdf.on('data', (c: Buffer) => chunks.push(c));
    pdf.on('end', () => resolve(Buffer.concat(chunks)));
    pdf.on('error', reject);
    pdf.end();
  });
}
