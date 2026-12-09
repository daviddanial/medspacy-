import type { NotificationType } from '@prisma/client';
import type { Tx } from '../../lib/prisma.js';

/** Bilingual templates. Placeholders: {jobNumber}, {amount}, {customer}, {time}, {vehicle}. */
const T: Partial<Record<NotificationType, { en: [string, string]; am: [string, string] }>> = {
  AUTO_CLOSED: { en: ['Closed automatically', '{number}: {what} — the day passed'], am: ['በራሱ ተዘግቷል', '{number}: {what} — ቀኑ አልፏል'] },
  JOB_ASSIGNED: { en: ['New job assigned', 'You were assigned to {jobNumber}'], am: ['አዲስ ሥራ ተመድቧል', 'ለ{jobNumber} ተመድበዋል'] },
  JOB_STARTED: { en: ['Job started', '{jobNumber}: team is en route'], am: ['ሥራ ተጀምሯል', '{jobNumber}: ቡድኑ በመንገድ ላይ ነው'] },
  ARRIVED_AT_PICKUP: { en: ['Arrived at pickup', '{jobNumber}: team arrived at pickup'], am: ['መነሻ ደርሰዋል', '{jobNumber}: ቡድኑ መነሻ ቦታ ደርሷል'] },
  JOB_COMPLETION_PENDING: { en: ['Completion awaiting approval', '{jobNumber} was submitted as completed'], am: ['ማጠናቀቂያ ማረጋገጫ ይጠብቃል', '{jobNumber} እንደተጠናቀቀ ቀርቧል'] },
  JOB_COMPLETED: { en: ['Job completed', '{jobNumber} is completed'], am: ['ሥራ ተጠናቋል', '{jobNumber} ተጠናቋል'] },
  EXPENSE_SUBMITTED: { en: ['Expense submitted', 'An expense of {amount} ETB needs approval'], am: ['ወጪ ቀርቧል', '{amount} ብር ወጪ ማረጋገጫ ይፈልጋል'] },
  EXPENSE_APPROVED: { en: ['Expense approved', 'Your expense was approved'], am: ['ወጪ ጸድቋል', 'ያቀረቡት ወጪ ጸድቋል'] },
  EXPENSE_REJECTED: { en: ['Expense rejected', 'Your expense was rejected'], am: ['ወጪ ውድቅ ሆኗል', 'ያቀረቡት ወጪ ውድቅ ሆኗል'] },
  GPS_UNAVAILABLE: { en: ['GPS unavailable', '{vehicle} stopped reporting location'], am: ['GPS አይሰራም', '{vehicle} አካባቢውን መላክ አቁሟል'] },
  APPOINTMENT_UPCOMING: { en: ['Upcoming move', '{customer} at {time}'], am: ['የሚመጣ ቀጠሮ', '{customer} በ{time}'] },
  DOCUMENT_EXPIRING: { en: ['Document expiring', '{vehicle}: document expires soon'], am: ['ሰነድ ጊዜው እያለቀ ነው', '{vehicle}: ሰነድ በቅርቡ ያበቃል'] },
};

const fill = (s: string, p: Record<string, string>) => s.replace(/\{(\w+)\}/g, (_, k: string) => p[k] ?? '');

/**
 * In-app notification (works with PostgreSQL only). A separate dispatcher (scheduler) pushes rows
 * with pushed_at IS NULL through the PushProvider (FCM later) — the domain code never calls FCM.
 */
export async function notify(tx: Tx, userId: string, type: NotificationType, payload: Record<string, string>) {
  const t = T[type] ?? { en: [type, ''], am: [type, ''] };
  await tx.notification.create({
    data: {
      userId, type,
      titleEn: fill(t.en[0], payload), bodyEn: fill(t.en[1], payload),
      titleAm: fill(t.am[0], payload), bodyAm: fill(t.am[1], payload),
      entityType: payload.jobId ? 'job' : payload.expenseId ? 'expense' : null,
      entityId: payload.jobId ?? payload.expenseId ?? null,
    },
  });
}

export interface PushProvider { send(tokens: string[], title: string, body: string, data: Record<string, string>): Promise<void> }
export const noopPush: PushProvider = { async send() { /* FCM adapter plugs in here in the Firebase phase */ } };

export interface SmsProvider { send(toE164: string, body: string): Promise<{ providerMessageId: string }> }
/** Generic HTTP SMS gateway (most Ethiopian aggregators expose a simple REST API). */
export function httpSmsProvider(url: string, apiKey: string, sender: string): SmsProvider {
  return {
    async send(to, body) {
      const r = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${apiKey}` }, body: JSON.stringify({ to, from: sender, message: body }) });
      if (!r.ok) throw new Error(`SMS gateway ${r.status}`);
      const j = (await r.json()) as { id?: string };
      return { providerMessageId: j.id ?? '' };
    },
  };
}
