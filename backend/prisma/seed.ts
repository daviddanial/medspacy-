/**
 * Idempotent seed: roles, permissions, matrix, expense categories (incl. wireframe labels),
 * materials, settings. NO users, NO customers, NO fake business records.
 * The first admin is created with `npm run create-admin` (interactive, never hardcoded).
 */
import { PrismaClient, type RoleCode, type ExpenseScope, type ExpenseKind } from '@prisma/client';
import { ROLE_MATRIX, P } from '../src/middleware/permissions.js';
import { SETTING_DEFAULTS } from '../src/modules/settings/settings.service.js';

const prisma = new PrismaClient();

const CATEGORIES: { code: string; en: string; am: string; scope: ExpenseScope; kind: ExpenseKind; emp?: boolean; job?: boolean; veh?: boolean; order: number }[] = [
  // ---- DAILY (wireframe 2) — labels editable by admin ----
  { code: 'LABOR', en: 'Labor', am: 'የጉልበት ሠራተኛ', scope: 'DAILY', kind: 'WAGE', emp: true, job: true, order: 1 },
  { code: 'PACKERS', en: 'Packers', am: 'አሻጊዎች', scope: 'DAILY', kind: 'WAGE', emp: true, job: true, order: 2 },
  { code: 'SUPERVISOR', en: 'Supervisor', am: 'ሱፐርቫይዘር', scope: 'DAILY', kind: 'OPERATIONAL', job: true, order: 3 },
  { code: 'DRIVER', en: 'Driver', am: 'ሹፌር', scope: 'DAILY', kind: 'OPERATIONAL', job: true, order: 4 },
  { code: 'COMPETITOR', en: 'Competitor', am: 'ተወዳዳሪ', scope: 'DAILY', kind: 'OPERATIONAL', job: true, order: 5 }, // meaning defined by owner
  { code: 'JORDAN', en: 'Jordan', am: 'ጆርዳን', scope: 'DAILY', kind: 'OPERATIONAL', job: true, order: 6 }, // meaning defined by owner
  { code: 'STAIRS', en: 'Stairs', am: 'ደረጃ', scope: 'DAILY', kind: 'OPERATIONAL', job: true, order: 7 },
  { code: 'CONVEYOR', en: 'Conveyor', am: 'ማጓጓዣ (ኮንቬየር)', scope: 'DAILY', kind: 'OPERATIONAL', job: true, order: 8 },
  { code: 'ADDITIONAL', en: 'Additional', am: 'ተጨማሪ', scope: 'DAILY', kind: 'OPERATIONAL', job: true, order: 9 },
  { code: 'MISC', en: 'Miscellaneous', am: 'ልዩ ልዩ', scope: 'DAILY', kind: 'OTHER', order: 10 },
  { code: 'BONUS_LABOR', en: 'Labor bonus', am: 'የሠራተኛ ጉርሻ', scope: 'DAILY', kind: 'BONUS', emp: true, job: true, order: 11 },
  { code: 'BONUS_PACKER', en: 'Packer bonus', am: 'የአሻጊ ጉርሻ', scope: 'DAILY', kind: 'BONUS', emp: true, job: true, order: 12 },
  { code: 'BONUS_SUPERVISOR', en: 'Supervisor bonus', am: 'የሱፐርቫይዘር ጉርሻ', scope: 'DAILY', kind: 'BONUS', emp: true, job: true, order: 13 },
  { code: 'BONUS_DRIVER', en: 'Driver bonus', am: 'የሹፌር ጉርሻ', scope: 'DAILY', kind: 'BONUS', emp: true, job: true, order: 14 },
  { code: 'FUEL_DAILY', en: 'Fuel (job)', am: 'ነዳጅ (ለሥራ)', scope: 'DAILY', kind: 'FUEL', veh: true, order: 15 },
  { code: 'OTHER_OPERATIONAL', en: 'Other operational', am: 'ሌላ የሥራ ወጪ', scope: 'DAILY', kind: 'OPERATIONAL', order: 16 },
  { code: 'DAMAGE_SETTLEMENT', en: 'Damage settlement', am: 'የጉዳት ካሳ', scope: 'DAILY', kind: 'DAMAGE_SETTLEMENT', job: true, order: 17 },
  // ---- MONTHLY (wireframe 3) ----
  { code: 'FUEL_MONTHLY', en: 'Fuel', am: 'ነዳጅ', scope: 'MONTHLY', kind: 'FUEL', veh: true, order: 101 },
  { code: 'PAINT_MATERIALS', en: 'Paints & packing materials', am: 'ቀለም እና የማሸጊያ ዕቃዎች', scope: 'MONTHLY', kind: 'MATERIALS_PURCHASE', order: 102 },
  { code: 'VEHICLE_REPAIR', en: 'Vehicle repair', am: 'የመኪና ጥገና', scope: 'MONTHLY', kind: 'MAINTENANCE', veh: true, order: 103 },
  { code: 'ENGINE_OIL', en: 'Engine oil', am: 'የሞተር ዘይት', scope: 'MONTHLY', kind: 'MAINTENANCE', veh: true, order: 104 },
  { code: 'HOUSE_RENT', en: 'House rent', am: 'የቤት ኪራይ', scope: 'MONTHLY', kind: 'RENT', order: 105 },
  { code: 'DONATION', en: 'Donations', am: 'ልገሳ', scope: 'MONTHLY', kind: 'DONATION', order: 106 },
  { code: 'TAX_FEES', en: 'Taxes, licences & fees', am: 'ግብር፣ ፈቃድ እና ክፍያዎች', scope: 'MONTHLY', kind: 'TAX_FEE', order: 107 },
  { code: 'OTHER_MONTHLY', en: 'Other', am: 'ሌላ', scope: 'MONTHLY', kind: 'OTHER', order: 108 },
];

const MATERIALS = [
  ['BOX_LARGE', 'Large carton box', 'ትልቅ ካርቶን', 'pcs'], ['BOX_MEDIUM', 'Medium carton box', 'መካከለኛ ካርቶን', 'pcs'],
  ['TAPE', 'Packing tape', 'ማሸጊያ ፕላስተር', 'roll'], ['BUBBLE_WRAP', 'Bubble wrap', 'ባብል ራፕ', 'm'],
  ['STRETCH_FILM', 'Stretch film', 'ስትሬች ፊልም', 'roll'], ['BLANKET', 'Moving blanket', 'ብርድ ልብስ (ማጓጓዣ)', 'pcs'],
] as const;

async function main() {
  for (const code of Object.values(P)) await prisma.permission.upsert({ where: { code }, create: { code }, update: {} });
  for (const [role, perms] of Object.entries(ROLE_MATRIX)) {
    const r = await prisma.role.upsert({ where: { code: role as RoleCode }, create: { code: role as RoleCode, name: role }, update: {} });
    for (const code of perms) {
      const p = await prisma.permission.findUniqueOrThrow({ where: { code } });
      await prisma.rolePermission.upsert({ where: { roleId_permissionId: { roleId: r.id, permissionId: p.id } }, create: { roleId: r.id, permissionId: p.id }, update: {} });
    }
  }
  for (const c of CATEGORIES) {
    await prisma.expenseCategory.upsert({
      where: { code: c.code },
      create: { code: c.code, nameEn: c.en, nameAm: c.am, scope: c.scope, kind: c.kind, requiresEmployee: !!c.emp, requiresJob: !!c.job, requiresVehicle: !!c.veh, sortOrder: c.order },
      update: {}, // never overwrite admin renames
    });
  }
  for (const [code, en, am, unit] of MATERIALS) await prisma.material.upsert({ where: { code }, create: { code, nameEn: en, nameAm: am, unit }, update: {} });
  for (const [key, value] of Object.entries(SETTING_DEFAULTS)) {
    await prisma.applicationSetting.upsert({ where: { key }, create: { key, value: value as never }, update: {} });
  }
  console.log('Seed complete. Now run: npm run create-admin');
}

main().finally(() => prisma.$disconnect());
