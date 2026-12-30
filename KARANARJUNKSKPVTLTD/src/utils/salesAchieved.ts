// What a rep achieved against a monthly target, worked out one way for the
// rep's page, Team Performance and the mobile app (field_sales_models.dart).
//
//   Invoice achieved: net sales, after returns, billed in the month to the
//                     rep's customers.
//   Payment achieved: payments received in the month from the rep's customers,
//                     whoever recorded them.
//
// A rep's customers are the retailers assigned to them, plus everyone in their
// districts. Shop-counter (POS) customers only count when assigned by name:
// they are not on a rep's customer list, and their payments sit on the bill
// rather than in the payments record.
import { erpRecordDate } from './dateRanges';
import { resolveSalesBill, type RawSalesOrder } from './salesReport';

export interface RepScope {
    assignedRetailers?: unknown;
    assignedDistricts?: unknown;
}

export interface ScopeRetailer {
    id: string;
    district?: unknown;
    channel?: unknown;
}

const names = (v: unknown): string[] =>
    Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string').map(x => x.trim()).filter(Boolean) : [];
const key = (v: unknown): string => (typeof v === 'string' ? v.trim().toLowerCase() : '');

/** Ids of the retailers that count for a rep. A blank district matches nobody. */
export function repCustomerIds(rep: RepScope, retailers: ScopeRetailer[]): Set<string> {
    const ids = new Set(names(rep.assignedRetailers));
    const districts = new Set(names(rep.assignedDistricts).map(d => d.toLowerCase()));
    return new Set(retailers
        .filter(r => ids.has(r.id) || (r.channel !== 'pos' && districts.has(key(r.district))))
        .map(r => r.id));
}

export interface PaymentRecord {
    amount?: unknown;
    paymentDate?: unknown;
    createdAt?: unknown;
}

/**
 * The month (YYYY-MM, India time) a payment was received. Payments saved with
 * "mark paid" carry no payment date, so the day they were entered is used.
 */
export function paymentMonth(p: PaymentRecord): string {
    const day = (p.paymentDate ? erpRecordDate(p.paymentDate) : null) ?? (p.createdAt ? erpRecordDate(p.createdAt) : null);
    return day ? day.slice(0, 7) : '';
}

const rupees = (n: number) => Math.round(n * 100) / 100;

export function paidInMonth(payments: PaymentRecord[], month: string): number {
    return rupees(payments.reduce((t, p) => {
        const amount = Number(p.amount ?? 0);
        return paymentMonth(p) === month && Number.isFinite(amount) ? t + amount : t;
    }, 0));
}

/** Net sales billed in `month`, by retailer id. */
export function invoicedByRetailer(orders: { id: string; data: RawSalesOrder & { retailerId?: unknown } }[], month: string): Map<string, number> {
    const out = new Map<string, number>();
    for (const { id, data } of orders) {
        const retailerId = typeof data.retailerId === 'string' ? data.retailerId.trim() : '';
        const bill = retailerId ? resolveSalesBill(id, data) : null;
        if (bill?.date.startsWith(month)) out.set(retailerId, rupees((out.get(retailerId) ?? 0) + bill.netSales));
    }
    return out;
}

export function sumFor(ids: Iterable<string>, byRetailer: ReadonlyMap<string, number>): number {
    let total = 0;
    for (const id of ids) total += byRetailer.get(id) ?? 0;
    return rupees(total);
}
