import { describe, expect, it } from 'vitest';
import { priceQuote, type PricingRates } from '../../src/modules/quotes/pricing-engine.js';

const rates: PricingRates = {
  vehicleBase: { ISUZU_FSR: '6000' }, includedKm: 10, perKm: '80', laborPerPersonDay: '700',
  perFloorPerPersonNoElevator: '50', longCarryPer10m: '100', assemblyPerItem: '150',
  specialItem: { PIANO: '2500' }, materials: { BOX_LARGE: '60' }, weekendSurchargePct: '10', holidaySurchargePct: '25', minimumCharge: '3000',
};

describe('pricing engine', () => {
  it('itemises and totals', () => {
    const q = priceQuote(rates, {
      vehicleType: 'ISUZU_FSR', vehicleCount: 1, distanceKm: 15, crewSize: 6, days: 1, pickupFloor: 3, pickupHasElevator: false,
      destinationFloor: 2, destinationHasElevator: true, longCarryMeters: 25, assemblyItems: 2, specialItems: { PIANO: 1 },
      materials: { BOX_LARGE: 20 }, isWeekend: true, isHoliday: false, discount: '500',
    });
    // 6000 + 400 + 4200 + 900 + 300 + 300 + 2500 + 1200 = 15800 ; +10% = 17380 ; -500 = 16880
    expect(q.subtotal).toBe('17380.00');
    expect(q.total).toBe('16880.00');
    expect(q.lines.find((l) => l.lineType === 'STAIRS')?.amount).toBe('900.00');
  });
  it('minimum charge', () => {
    const q = priceQuote(rates, { vehicleType: 'NONE', vehicleCount: 0, distanceKm: 0, crewSize: 1, days: 1, pickupFloor: 0, pickupHasElevator: true, destinationFloor: 0, destinationHasElevator: true, longCarryMeters: 0, assemblyItems: 0, specialItems: {}, materials: {}, isWeekend: false, isHoliday: false });
    expect(q.total).toBe('3000.00');
  });
});
