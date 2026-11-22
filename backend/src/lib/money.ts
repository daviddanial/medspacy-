import Decimal from 'decimal.js';

/**
 * All money is handled with decimal.js and serialised as STRING ("20000.00") in JSON.
 * Never use JS number for ETB amounts.
 */
Decimal.set({ precision: 28, rounding: Decimal.ROUND_HALF_UP });

export type MoneyLike = Decimal.Value | { toString(): string };

export const money = (v: MoneyLike | null | undefined): Decimal => new Decimal(v == null ? 0 : v.toString());
export const sum = (values: MoneyLike[]): Decimal => values.reduce<Decimal>((acc, v) => acc.plus(money(v)), new Decimal(0));
export const toMoneyString = (d: Decimal): string => d.toDecimalPlaces(2).toFixed(2);
export const ZERO = new Decimal(0);
export { Decimal };
