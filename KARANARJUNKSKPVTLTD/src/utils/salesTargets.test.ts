import { describe, expect, it } from 'vitest';
import { previousMonth, resolveTargets, toTarget } from './salesTargets';

describe('sales targets', () => {
    const nov = { userId: 'a', month: '2026-11', invoiceTarget: 100, paymentTarget: 80 };
    const dec = { userId: 'a', month: '2026-12', invoiceTarget: 250, paymentTarget: 0 };
    it('uses the month\'s own target, whatever order the documents arrive in', () => {
        const want = { invoice: 250, payment: 0, hasDoc: true, carriedFrom: '' };
        expect(resolveTargets([nov, dec], '2026-12').a).toEqual(want);
        expect(resolveTargets([dec, nov], '2026-12').a).toEqual(want);
    });
    it('carries last month forward until one is set, but only one month', () => {
        expect(resolveTargets([nov], '2026-12').a).toEqual({ invoice: 100, payment: 80, hasDoc: false, carriedFrom: '2026-11' });
        expect(resolveTargets([nov], '2027-01').a).toBeUndefined();
    });
    it('crosses the year end and rejects bad values', () => {
        expect(previousMonth('2027-01')).toBe('2026-12');
        expect([toTarget('5000'), toTarget('-1'), toTarget('abc'), toTarget(null)]).toEqual([5000, 0, 0, 0]);
    });
});
