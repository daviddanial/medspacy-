import { addisLocalDate } from './ethiopian-calendar.js';
import { addDays } from './business-time.js';

export type CompletionBucket = 'TODAY' | 'YESTERDAY' | 'EARLIER';

export const COMPLETION_COLORS: Record<CompletionBucket, { hex: string; labelEn: string; labelAm: string }> = {
  TODAY: { hex: '#D32F2F', labelEn: 'Today', labelAm: 'ዛሬ' },
  YESTERDAY: { hex: '#F9A825', labelEn: 'Yesterday', labelAm: 'ትናንት' },
  EARLIER: { hex: '#2E7D32', labelEn: 'Earlier', labelAm: 'ቀደም ብሎ' },
};

/** Uses the ACTUAL completion instant, evaluated as an Addis Ababa calendar day. */
export function completionBucket(completedAt: Date, now: Date = new Date()): CompletionBucket {
  const c = addisLocalDate(completedAt);
  const today = addisLocalDate(now);
  const same = (a: typeof c, b: typeof c) => a.year === b.year && a.month === b.month && a.day === b.day;
  if (same(c, today)) return 'TODAY';
  if (same(c, addDays(today, -1))) return 'YESTERDAY';
  return 'EARLIER';
}
