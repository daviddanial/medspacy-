/**
 * Pure quote calculator. Rates live in application_settings ("pricing.*") so the owner can tune them.
 * Output lines are stored as quote_lines; the accepted total becomes the appointment's estimated price.
 */
import { Decimal, money, sum, toMoneyString } from '../../lib/money.js';

export interface PricingRates {
  vehicleBase: Record<string, string>; // per vehicle type, includes first N km
  includedKm: number;
  perKm: string; // beyond includedKm
  laborPerPersonDay: string;
  perFloorPerPersonNoElevator: string; // stairs carry, per floor above ground
  longCarryPer10m: string;
  assemblyPerItem: string;
  specialItem: Record<string, string>; // PIANO, SAFE, AQUARIUM, SERVER_RACK
  materials: Record<string, string>; // per unit sale price
  weekendSurchargePct: string; // Saturday/Sunday
  holidaySurchargePct: string; // Ethiopian public holidays
  minimumCharge: string;
}

export interface QuoteInput {
  vehicleType: string;
  vehicleCount: number;
  distanceKm: number;
  crewSize: number;
  days: number;
  pickupFloor: number;
  pickupHasElevator: boolean;
  destinationFloor: number;
  destinationHasElevator: boolean;
  longCarryMeters: number;
  assemblyItems: number;
  specialItems: Record<string, number>;
  materials: Record<string, number>;
  isWeekend: boolean;
  isHoliday: boolean;
  discount?: string;
  vatRate?: string; // "0.15" when VAT-registered
}

export interface QuoteLineOut { lineType: string; description: string; quantity: string; unitPrice: string; amount: string }

export function priceQuote(r: PricingRates, q: QuoteInput) {
  const lines: QuoteLineOut[] = [];
  const add = (lineType: string, description: string, qty: Decimal.Value, unit: Decimal.Value) => {
    const amount = money(qty).times(money(unit));
    if (amount.gt(0)) lines.push({ lineType, description, quantity: money(qty).toString(), unitPrice: toMoneyString(money(unit)), amount: toMoneyString(amount) });
  };

  add('TRANSPORT', `${q.vehicleType} truck`, q.vehicleCount, r.vehicleBase[q.vehicleType] ?? '0');
  add('TRANSPORT', `Distance beyond ${r.includedKm} km`, Math.max(0, q.distanceKm - r.includedKm) * q.vehicleCount, r.perKm);
  add('LABOR', 'Crew (person-days)', q.crewSize * q.days, r.laborPerPersonDay);
  const floors = (q.pickupHasElevator ? 0 : q.pickupFloor) + (q.destinationHasElevator ? 0 : q.destinationFloor);
  add('STAIRS', 'Stairs carry (floors × crew)', floors * q.crewSize, r.perFloorPerPersonNoElevator);
  add('LONG_CARRY', 'Long carry (per 10 m)', Math.ceil(q.longCarryMeters / 10), r.longCarryPer10m);
  add('ASSEMBLY', 'Disassembly / reassembly', q.assemblyItems, r.assemblyPerItem);
  for (const [k, n] of Object.entries(q.specialItems)) add('SPECIAL_ITEM', k, n, r.specialItem[k] ?? '0');
  for (const [k, n] of Object.entries(q.materials)) add('PACKING_MATERIALS', k, n, r.materials[k] ?? '0');

  let subtotal = sum(lines.map((l) => l.amount));
  const surchargePct = money(q.isHoliday ? r.holidaySurchargePct : q.isWeekend ? r.weekendSurchargePct : 0);
  if (surchargePct.gt(0)) {
    const s = subtotal.times(surchargePct).div(100);
    lines.push({ lineType: 'SURCHARGE', description: q.isHoliday ? 'Holiday surcharge' : 'Weekend surcharge', quantity: '1', unitPrice: toMoneyString(s), amount: toMoneyString(s) });
    subtotal = subtotal.plus(s);
  }
  if (subtotal.lt(money(r.minimumCharge))) {
    const top = money(r.minimumCharge).minus(subtotal);
    lines.push({ lineType: 'OTHER', description: 'Minimum charge adjustment', quantity: '1', unitPrice: toMoneyString(top), amount: toMoneyString(top) });
    subtotal = money(r.minimumCharge);
  }
  const discount = Decimal.min(money(q.discount ?? 0), subtotal);
  const taxable = subtotal.minus(discount);
  const vat = taxable.times(money(q.vatRate ?? 0)).toDecimalPlaces(2);
  return { lines, subtotal: toMoneyString(subtotal), discount: toMoneyString(discount), vatAmount: toMoneyString(vat), total: toMoneyString(taxable.plus(vat)) };
}
