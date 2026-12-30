import { describe, expect, it } from 'vitest';
import { invoicedByRetailer, paidInMonth, paymentMonth, repCustomerIds, sumFor } from './salesAchieved';

const ts = (iso: string) => ({ toDate: () => new Date(iso) });

describe('customers that count for a rep', () => {
    const retailers = [
        { id: 'a', district: 'Pune' }, { id: 'b', district: ' pune ' }, { id: 'c', district: 'Nashik' },
        { id: 'd' }, { id: 'e', district: '' }, { id: 'pos1', district: 'Pune', channel: 'pos' }, { id: 'pos2', channel: 'pos' },
    ];
    const ids = (rep: object) => [...repCustomerIds(rep, retailers)];
    it('are the assigned ones plus their districts, each once', () => {
        expect(ids({ assignedRetailers: ['c', 'a'], assignedDistricts: ['PUNE'] })).toEqual(['a', 'b', 'c']);
    });
    it('a blank or missing district never matches customers without one', () => {
        expect(ids({ assignedDistricts: ['', '  '] })).toEqual([]);
        expect(ids({})).toEqual([]);
        expect(ids({ assignedRetailers: null, assignedDistricts: 'Pune' })).toEqual([]);
    });
    it('counter customers count only when assigned by name, unknown ids never', () => {
        expect(ids({ assignedRetailers: ['pos2', 'gone'] })).toEqual(['pos2']);
    });
});

describe('payment achieved', () => {
    it('uses the payment date, or the India-time entry day when there is none', () => {
        expect(paymentMonth({ paymentDate: '2026-12-01', createdAt: ts('2026-11-30T10:00:00Z') })).toBe('2026-12');
        // 1 Dec 00:30 in India is still 30 Nov in UTC.
        expect(paymentMonth({ createdAt: ts('2026-11-30T19:00:00Z') })).toBe('2026-12');
        expect(paymentMonth({ paymentDate: '', createdAt: ts('2026-12-15T05:00:00Z') })).toBe('2026-12');
        expect(paymentMonth({ paymentDate: 'soon' })).toBe('');
        expect(paymentMonth({ createdAt: null })).toBe('');
    });
    it('adds only that month and skips amounts that are not numbers', () => {
        const rows = [
            { amount: 1000.1, paymentDate: '2026-12-02' }, { amount: '500.2', createdAt: ts('2026-12-09T05:00:00Z') },
            { amount: 'abc', paymentDate: '2026-12-02' }, { amount: 9999, paymentDate: '2026-11-30' }, { amount: 7 },
        ];
        expect(paidInMonth(rows, '2026-12')).toBe(1500.3);
        expect(paidInMonth(rows, '2027-01')).toBe(0);
    });
});

describe('invoice achieved', () => {
    const order = (id: string, data: object) => ({ id, data: { orderNumber: `SO-${id}`, ...data } });
    it('is net of returns, by bill date, for bills with a customer', () => {
        const got = invoicedByRetailer([
            order('1', { retailerId: 'a', grandTotal: 1000, invoiceDate: '2026-12-01' }),
            order('2', { retailerId: ' a ', grandTotal: 250, invoiceDate: '2026-12-31' }),
            order('3', { retailerId: 'a', grandTotal: 400, invoiceDate: '2026-11-30' }),
            order('4', { grandTotal: 700, invoiceDate: '2026-12-05' }),
            order('5', { retailerId: 'b', grandTotal: 80, invoiceDate: '2026-12-05', deleted: true, isDeleted: true }),
        ], '2026-12');
        expect(got.get('a')).toBe(1250);
        expect(sumFor(['a', 'missing'], got)).toBe(1250);
        expect(got.has('')).toBe(false);
        expect(got.has('b')).toBe(false);
    });
});
