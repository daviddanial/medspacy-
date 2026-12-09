import { prisma } from '../../lib/prisma.js';

/** Defaults are seeded; this map is the fallback + documentation of every setting key. */
export const SETTING_DEFAULTS = {
  'company.name': 'Bet Movers & Packers',
  'company.logo_storage_key': 'branding/logo.png',
  'company.tin': null as string | null,
  'company.address': '',
  'company.phone': '',
  'finance.currency': 'ETB',
  'finance.revenue_recognition': 'ON_COMPLETION', // ON_COMPLETION | ON_INVOICE (future)
  'finance.vat_registered': false,
  'finance.vat_rate': '0.15',
  'finance.withholding_rate': '0.02',
  'finance.salary_expense_basis': 'ACCRUAL', // ACCRUAL (salary month) | CASH (payment date)
  'finance.fiscal_calendar': 'ETHIOPIAN', // ETHIOPIAN (Hamle 1 – Sene 30) | GREGORIAN
  'finance.expense_approval_required': true,
  'jobs.completion_requires_approval': true,
  'jobs.default_duration_hours': 6,
  'jobs.auto_close_enabled': true, // Fix 08: close past days automatically
  'jobs.auto_close_grace_hours': 0, // hours after midnight before a past day is closed
  'gps.phone_interval_seconds': 15,
  'gps.phone_distance_filter_m': 25,
  'gps.live_threshold_seconds': 120, // fresher than this => LIVE
  'gps.offline_threshold_seconds': 900, // older than this => OFFLINE
  'gps.retention_months': 12,
  'gps.speed_limit_kmh': 80,
  'gps.idle_alert_minutes': 30,
  'gps.work_hours': { start: '06:00', end: '21:00' },
  'notifications.reminder_hours_before': 24,
  'reports.daily_summary_time': '20:00',
  'sms.enabled': false,
} as const;

type Key = keyof typeof SETTING_DEFAULTS;
const cache = new Map<string, { v: unknown; at: number }>();

export async function getSetting<T>(key: Key | string, fallback?: T): Promise<T> {
  const hit = cache.get(key);
  if (hit && Date.now() - hit.at < 60_000) return hit.v as T;
  const row = await prisma.applicationSetting.findUnique({ where: { key } });
  const v = (row?.value ?? (SETTING_DEFAULTS as Record<string, unknown>)[key] ?? fallback) as T;
  cache.set(key, { v, at: Date.now() });
  return v;
}

export const invalidateSetting = (key: string) => cache.delete(key);
