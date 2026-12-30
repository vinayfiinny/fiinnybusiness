// What a salesperson may type into a phone or amount box. The mobile app has
// the same rules (field_sales/sales_input.dart); keep the two in step.

/** Most a rep can claim in one expense; firestore.rules has the same limit. */
export const MAX_EXPENSE = 1_000_000;
/** One visit's order or collection: ₹1 crore. Anything above is a typing slip. */
export const MAX_VISIT_AMOUNT = 10_000_000;
/** One rep's target for a month: ₹100 crore. */
export const MAX_TARGET = 1_000_000_000;

/**
 * Digits of an Indian mobile as they are typed or pasted: at most 10, with a
 * leading 0, 91 or +91 removed once the whole number is there. Eleven digits
 * that start with 91 stay as typed (and invalid), so the last digit of a number
 * typed with its country code is never silently dropped.
 */
export function mobileDigits(raw: string): string {
    const digits = raw.replace(/\D/g, '').replace(/^(?:0091|91|0)(?=\d{10}$)/, '');
    return digits.startsWith('91') && digits.length === 11 ? digits : digits.slice(0, 10);
}

/** Blank is fine (a phone is optional); anything else must be a real mobile. */
export const isMobileOk = (v: string): boolean =>
    v.trim() === '' || (/^[6-9]\d{9}$/.test(v.trim()) && !/^(\d)\1{9}$/.test(v.trim()));

/**
 * An amount box's next text: digits with up to two decimals. ₹, commas and
 * spaces in a pasted amount are dropped; letters, a minus sign or a second dot
 * leave the box as it was.
 */
export function amountText(raw: string, previous: string): string {
    const v = raw.replace(/[₹,\s]/g, '');
    return /^\d{0,10}(\.\d{0,2})?$/.test(v) ? v : previous;
}

/** The amount in rupees, or null when the box is blank or zero. */
export function toAmount(s: string): number | null {
    const n = Number(s.replace(/,/g, ''));
    return s.trim() && Number.isFinite(n) && n > 0 ? Math.round(n * 100) / 100 : null;
}

export const isAmountOk = (s: string, max: number): boolean =>
    s.trim() === '' || (Number.isFinite(Number(s)) && Number(s) >= 0 && Number(s) <= max);

/** A shop needs a real name: two characters or more, with a letter in it. */
export const isShopNameOk = (v: string): boolean => v.trim().length >= 2 && /\p{L}/u.test(v);

/** A person's name as typed, without digits. */
export const personText = (raw: string): string => raw.replace(/\p{Nd}/gu, '');
