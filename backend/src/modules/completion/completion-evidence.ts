/**
 * PURE completion rules (unit-tested).
 *
 * Workflow (Fix 01):
 *   1. DRIVER (or supervisor) taps "Finish job". The app takes a fresh GPS fix, opens the map
 *      centred on it with the destination marker, the driver confirms or adjusts the pin, adds an
 *      optional photo / recipient name / note, and submits.          -> job PENDING_APPROVAL
 *   2. DISPATCHER (or admin) reviews on the map (driver pin, GPS fix, destination, distances, flags),
 *      optionally calls the driver/customer, and CONFIRMS by stating HOW it was verified, or REJECTS.
 *                                                                     -> COMPLETED (or back to UNLOADING)
 * The completion time used for "today/yesterday" colours and the P&L month is the DRIVER's
 * submission time; the confirmation time is stored separately.
 */
import { z } from 'zod';
import { distanceM } from '../../lib/geo.js';

export const CONFIRMATION_METHODS = [
  'MAP_LOCATION_MATCH', // driver pin is inside the destination radius and no flags
  'PHONE_CALL_CUSTOMER', // dispatcher called the customer, who confirmed
  'PHONE_CALL_DRIVER', // dispatcher called the driver (weakest — needs a note)
  'CUSTOMER_OTP', // customer gave the delivery code to the driver
  'PHOTO_EVIDENCE', // photos of delivered goods / signed delivery note
  'SITE_VISIT', // supervisor/dispatcher saw it in person
  'OTHER',
] as const;
export const ConfirmationMethod = z.enum(CONFIRMATION_METHODS);
export type ConfirmationMethod = z.infer<typeof ConfirmationMethod>;

export const EVIDENCE_FLAGS = [
  'NO_DESTINATION_PIN', // job destination has no coordinates -> cannot compare on map
  'FAR_FROM_DESTINATION', // final pin outside the destination radius
  'PIN_MOVED_FROM_GPS', // driver dragged the pin far from the phone's GPS fix
  'NO_GPS_FIX', // phone gave no fix (GPS off / indoors); pin is manual only
  'LOW_GPS_ACCURACY', // fix accuracy worse than the threshold
  'STALE_GPS_FIX', // fix older than 10 min at submission time
  'MOCK_LOCATION', // Android reported a mocked location
  'LEGACY_SUBMISSION', // finished under the old flow (before Fix 01) — no evidence was captured
  'STEPS_SKIPPED', // Fix 09: driver pressed "Finish job" before "Arrived at destination"
] as const;
export type EvidenceFlag = (typeof EVIDENCE_FLAGS)[number];

export interface CompletionEvidenceInput {
  pin: { lat: number; lng: number };
  pinSource: 'GPS_CONFIRMED' | 'MANUAL_ADJUSTED';
  gpsFix?: { lat: number; lng: number; accuracyM: number; recordedAt: Date; isMock?: boolean } | null;
  destination?: { lat: number; lng: number; radiusM: number } | null;
  submittedAt: Date;
}

export interface CompletionEvidence {
  flags: EvidenceFlag[];
  distanceToDestinationM: number | null;
  pinToGpsM: number | null;
  /** Methods the dispatcher may use without writing a justification. */
  methodsWithoutNote: ConfirmationMethod[];
}

export const THRESHOLDS = { pinMovedM: 150, lowAccuracyM: 100, staleFixMs: 10 * 60_000 };

export function evaluateEvidence(i: CompletionEvidenceInput): CompletionEvidence {
  const flags: EvidenceFlag[] = [];
  let distanceToDestinationM: number | null = null;
  let pinToGpsM: number | null = null;

  if (!i.destination) flags.push('NO_DESTINATION_PIN');
  else {
    distanceToDestinationM = Math.round(distanceM(i.pin.lat, i.pin.lng, i.destination.lat, i.destination.lng));
    if (distanceToDestinationM > i.destination.radiusM) flags.push('FAR_FROM_DESTINATION');
  }
  if (!i.gpsFix) flags.push('NO_GPS_FIX');
  else {
    pinToGpsM = Math.round(distanceM(i.pin.lat, i.pin.lng, i.gpsFix.lat, i.gpsFix.lng));
    if (pinToGpsM > THRESHOLDS.pinMovedM) flags.push('PIN_MOVED_FROM_GPS');
    if (i.gpsFix.accuracyM > THRESHOLDS.lowAccuracyM) flags.push('LOW_GPS_ACCURACY');
    if (i.submittedAt.getTime() - i.gpsFix.recordedAt.getTime() > THRESHOLDS.staleFixMs) flags.push('STALE_GPS_FIX');
    if (i.gpsFix.isMock) flags.push('MOCK_LOCATION');
  }
  return { flags, distanceToDestinationM, pinToGpsM, methodsWithoutNote: methodsWithoutNote(flags) };
}

/** Clean evidence: the map alone is enough. Any flag: only strong independent checks skip the note. */
export const methodsWithoutNote = (flags: readonly string[]): ConfirmationMethod[] =>
  flags.length === 0
    ? ['MAP_LOCATION_MATCH', 'PHONE_CALL_CUSTOMER', 'CUSTOMER_OTP', 'PHOTO_EVIDENCE', 'SITE_VISIT']
    : ['PHONE_CALL_CUSTOMER', 'CUSTOMER_OTP', 'SITE_VISIT'];

export const ConfirmInput = z.object({
  method: ConfirmationMethod,
  notes: z.string().trim().max(1000).optional(),
  calledNumber: z.string().regex(/^\+?\d{9,15}$/).optional(),
  operationId: z.string().uuid(),
});
export type ConfirmInput = z.infer<typeof ConfirmInput>;

/** Returns an error message, or null when the confirmation is acceptable. */
export function confirmationProblem(e: CompletionEvidence, c: ConfirmInput, hasPhotos: boolean): string | null {
  if (c.method === 'MAP_LOCATION_MATCH' && e.flags.length) {
    return `The map does not prove completion (${e.flags.join(', ')}). Confirm by phone, OTP, photo or site visit.`;
  }
  if (c.method === 'PHOTO_EVIDENCE' && !hasPhotos) return 'No photos were submitted with this completion.';
  if ((c.method === 'PHONE_CALL_CUSTOMER' || c.method === 'PHONE_CALL_DRIVER') && !c.calledNumber) return 'Enter the number you called.';
  const needsNote = !e.methodsWithoutNote.includes(c.method);
  if (needsNote && (!c.notes || c.notes.length < 10)) return 'Explain how you verified the completion (at least 10 characters).';
  return null;
}
