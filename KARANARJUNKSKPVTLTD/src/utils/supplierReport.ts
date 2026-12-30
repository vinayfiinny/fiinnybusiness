/**
 * Supplier Ledger → Reports: one row per supplier, worked out from the records
 * the supplier detail page uses, with the same formulas:
 *
 *   invoiced    = purchase orders (poAmount) + supplier bills (invAmount)
 *   paid        = supplier payments (pmtAmount)
 *   debit notes = supplier debit notes (dnAmount)
 *   outstanding = invoiced − paid − debit notes
 *
 * Deleted records are left out, as on the detail page. POs and payments belong
 * to a supplier by supplierId, else (older docs) by the supplier's exact name;
 * bills and debit notes by supplierId only — the same joins the detail page runs.
 *
 * With a period selected, a row shows the supplier's activity dated inside it,
 * the balance before it (opening) and the balance at its end (closing):
 *   closing = opening + invoiced − paid − debit notes
 * With "All dates", opening is 0 and closing is the current outstanding.
 *
 * Nothing here reads or writes Firestore.
 */
import {
    poAmount, invAmount, pmtAmount, dnAmount, poDateVal, invDateVal, dnDateVal,
    type SupplierPO, type SupplierInvoiceDoc, type SupplierPayment, type SupplierDebitNoteDoc,
} from './supplierAnalytics';
import { toIsoDate, inPeriod, type BillFilterState } from './billFilters';
import type { BillPaidInfo } from './supplierBillPayments';

/** Half a rupee of tolerance for rounding in stored amounts (same as supplierBillPayments). */
export const BALANCE_TOLERANCE = 0.5;

export interface ReportSupplier {
    id: string;
    name: string;
    phone?: string;
    email?: string;
    gstin?: string;
    address?: string;
    supplierType?: string;
    /** Totals saved on the supplier doc (what the Suppliers tab shows). */
    outstandingBalance?: number;
}

export interface ReportReminder {
    id?: string;
    supplierId?: string;
    reminderDate?: string;
    amount?: number;
    status?: string;
}

type Deletable = { id?: string; deleted?: boolean };
type ReportPayment = SupplierPayment & Deletable & { paymentDate?: string };

export interface SupplierReportInput {
    suppliers: ReportSupplier[];
    purchaseOrders: (SupplierPO & Deletable)[];
    invoices: (SupplierInvoiceDoc & Deletable)[];
    payments: ReportPayment[];
    /** null when debit notes could not be read: balances are then shown without them. */
    debitNotes: SupplierDebitNoteDoc[] | null;
    reminders: ReportReminder[];
    /** Paid status per bill (allocateSupplierPayments); null while it is not known. */
    billPaid: Map<string, BillPaidInfo> | null;
    period: BillFilterState;
    /** 'YYYY-MM-DD'. Reminders dated before this are overdue (same rule as the reminder lists). */
    today: string;
}

export type SupplierReportStatus = 'due' | 'settled' | 'advance';

export interface SupplierReportRow {
    id: string;
    name: string;
    phone: string;
    email: string;
    gstin: string;
    address: string;
    isTransporter: boolean;
    /** Records dated inside the period (all of them for "All dates"). */
    poCount: number;
    billCount: number;
    paymentCount: number;
    debitNoteCount: number;
    poAmount: number;
    billAmount: number;
    invoiced: number;
    paid: number;
    debitNotes: number;
    /** Balance before the period (0 for "All dates"). */
    opening: number;
    /** Balance at the end of the period (current outstanding for "All dates"). */
    closing: number;
    /** Bills in the period not yet fully paid today; null while paid status is unknown. */
    unpaidBills: number | null;
    /** Latest payment in the period. */
    lastPaymentDate: string | null;
    lastPurchaseDate: string | null;
    openReminders: number;
    overdueReminders: number;
    overdueAmount: number;
    /** Earliest open reminder date (overdue ones included). */
    nextReminderDate: string | null;
    status: SupplierReportStatus;
    /** Anything dated in the period. Always true for "All dates". */
    hasActivity: boolean;
    /** Saved supplier total differs from the records by more than the tolerance. */
    savedTotalDiffers: boolean;
}

export interface SupplierReportResult {
    rows: SupplierReportRow[];
    /** Records that belong to no supplier on file, so no row counts them. */
    unlinked: { purchaseOrders: number; invoices: number; payments: number; debitNotes: number };
}

/** Rounded to paise, so float noise never shows as ₹-0.00 or a ₹0.0000001 balance. */
const r2 = (n: number) => Math.round(n * 100) / 100;

const pmtIso = (p: ReportPayment) => toIsoDate(p.paymentDate ?? p.date ?? p.createdAt);

export const reportStatus = (closing: number): SupplierReportStatus =>
    closing > BALANCE_TOLERANCE ? 'due' : closing < -BALANCE_TOLERANCE ? 'advance' : 'settled';

export const REPORT_STATUS_LABEL: Record<SupplierReportStatus, string> = {
    due: 'Due', settled: 'Settled', advance: 'Advance paid',
};

interface Acc {
    poCount: number; billCount: number; paymentCount: number; debitNoteCount: number;
    poAmount: number; billAmount: number; paid: number; debitNotes: number;
    /** Sum of every record (+ invoiced / − paid / − debit notes) dated before the period. */
    before: number;
    /** Same, dated after it. */
    after: number;
    billIds: string[];
    lastPaymentDate: string | null;
    lastPurchaseDate: string | null;
}

const emptyAcc = (): Acc => ({
    poCount: 0, billCount: 0, paymentCount: 0, debitNoteCount: 0,
    poAmount: 0, billAmount: 0, paid: 0, debitNotes: 0, before: 0, after: 0,
    billIds: [], lastPaymentDate: null, lastPurchaseDate: null,
});

const maxIso = (a: string | null, b: string | null) => (!a ? b : !b ? a : a > b ? a : b);

/** Where a record dated `iso` falls against the period. Undated records count as before it. */
function placement(iso: string | null, f: BillFilterState): 'before' | 'in' | 'after' {
    if (inPeriod(iso, f)) return 'in';
    if (!iso) return 'before';
    switch (f.periodMode) {
        case 'month': return iso < `${f.month}-01` ? 'before' : 'after';
        case 'date': return iso < f.date ? 'before' : 'after';
        case 'range': return f.from && iso < f.from ? 'before' : 'after';
        default: return 'in';
    }
}

export function buildSupplierReport(input: SupplierReportInput): SupplierReportResult {
    const { suppliers, period } = input;
    const ids = new Set(suppliers.map(s => s.id));
    const idByName = new Map<string, string>();
    for (const s of suppliers) if (s.name && !idByName.has(s.name)) idByName.set(s.name, s.id);

    // POs/payments: supplierId, else the exact current name (the detail page's second query).
    const byIdOrName = (d: { supplierId?: string; supplierName?: string }) =>
        (d.supplierId && ids.has(d.supplierId) ? d.supplierId : undefined)
        ?? (d.supplierName ? idByName.get(d.supplierName) : undefined);
    const byId = (d: { supplierId?: string }) => (d.supplierId && ids.has(d.supplierId) ? d.supplierId : undefined);

    const accs = new Map<string, Acc>(suppliers.map(s => [s.id, emptyAcc()]));
    const unlinked = { purchaseOrders: 0, invoices: 0, payments: 0, debitNotes: 0 };

    /** Adds a signed amount to the right bucket; returns true when it falls in the period. */
    const place = (a: Acc, iso: string | null, signed: number) => {
        const where = placement(iso, period);
        if (where === 'before') a.before += signed;
        else if (where === 'after') a.after += signed;
        return where === 'in';
    };

    for (const po of input.purchaseOrders) {
        if (po.deleted) continue;
        const sid = byIdOrName(po);
        if (!sid) { unlinked.purchaseOrders++; continue; }
        const a = accs.get(sid)!;
        const amt = poAmount(po);
        const iso = toIsoDate(poDateVal(po));
        if (place(a, iso, amt)) {
            a.poCount++; a.poAmount += amt;
            a.lastPurchaseDate = maxIso(a.lastPurchaseDate, iso);
        }
    }
    for (const inv of input.invoices) {
        if (inv.deleted) continue;
        const sid = byId(inv);
        if (!sid) { unlinked.invoices++; continue; }
        const a = accs.get(sid)!;
        const amt = invAmount(inv);
        const iso = toIsoDate(invDateVal(inv));
        if (place(a, iso, amt)) {
            a.billCount++; a.billAmount += amt;
            if (inv.id) a.billIds.push(inv.id);
            a.lastPurchaseDate = maxIso(a.lastPurchaseDate, iso);
        }
    }
    for (const p of input.payments) {
        if (p.deleted) continue;
        const sid = byIdOrName(p);
        if (!sid) { unlinked.payments++; continue; }
        const a = accs.get(sid)!;
        const amt = pmtAmount(p);
        const iso = pmtIso(p);
        if (place(a, iso, -amt)) {
            a.paymentCount++; a.paid += amt;
            a.lastPaymentDate = maxIso(a.lastPaymentDate, iso);
        }
    }
    for (const n of input.debitNotes ?? []) {
        if (n.deleted) continue;
        const sid = byId(n);
        if (!sid) { unlinked.debitNotes++; continue; }
        const a = accs.get(sid)!;
        const amt = dnAmount(n);
        if (place(a, toIsoDate(dnDateVal(n)), -amt)) { a.debitNoteCount++; a.debitNotes += amt; }
    }

    // Open reminders, overdue = reminder date before today (the reminder lists' rule).
    const rem = new Map<string, { open: number; overdue: number; overdueAmount: number; next: string | null }>();
    for (const r of input.reminders) {
        if (r.status === 'completed' || !r.supplierId || !ids.has(r.supplierId)) continue;
        const cur = rem.get(r.supplierId) ?? { open: 0, overdue: 0, overdueAmount: 0, next: null };
        cur.open++;
        if (r.reminderDate && r.reminderDate < input.today) { cur.overdue++; cur.overdueAmount += Number(r.amount) || 0; }
        if (r.reminderDate && (!cur.next || r.reminderDate < cur.next)) cur.next = r.reminderDate;
        rem.set(r.supplierId, cur);
    }

    const rows = suppliers.map<SupplierReportRow>(s => {
        const a = accs.get(s.id)!;
        const invoiced = a.poAmount + a.billAmount;
        const opening = r2(a.before);
        const closing = r2(a.before + invoiced - a.paid - a.debitNotes);
        const current = r2(closing + a.after);
        const rm = rem.get(s.id);
        const unpaidBills = input.billPaid
            ? a.billIds.filter(id => { const info = input.billPaid!.get(id); return !!info && !info.fullyPaid; }).length
            : null;
        return {
            id: s.id,
            name: s.name || '—',
            phone: s.phone ?? '',
            email: s.email ?? '',
            gstin: s.gstin ?? '',
            address: s.address ?? '',
            isTransporter: s.supplierType === 'Transporter',
            poCount: a.poCount,
            billCount: a.billCount,
            paymentCount: a.paymentCount,
            debitNoteCount: a.debitNoteCount,
            poAmount: r2(a.poAmount),
            billAmount: r2(a.billAmount),
            invoiced: r2(invoiced),
            paid: r2(a.paid),
            debitNotes: r2(a.debitNotes),
            opening,
            closing,
            unpaidBills,
            lastPaymentDate: a.lastPaymentDate,
            lastPurchaseDate: a.lastPurchaseDate,
            openReminders: rm?.open ?? 0,
            overdueReminders: rm?.overdue ?? 0,
            overdueAmount: r2(rm?.overdueAmount ?? 0),
            nextReminderDate: rm?.next ?? null,
            status: reportStatus(closing),
            hasActivity: period.periodMode === 'all' || a.poCount + a.billCount + a.paymentCount + a.debitNoteCount > 0,
            // Compared only when debit notes were read, else the gap is just the missing notes.
            savedTotalDiffers: input.debitNotes !== null && typeof s.outstandingBalance === 'number'
                && Math.abs(s.outstandingBalance - current) > BALANCE_TOLERANCE,
        };
    });

    return { rows, unlinked };
}

/** Lower-case, every space removed: "Test  Supplier 1" and "testsupplier1" match. */
export const squash = (v: unknown) => String(v ?? '').toLowerCase().replace(/\s+/g, '');

/**
 * Search across name, phone, email, GSTIN and address, ignoring case and spaces.
 * A query with 3+ digits also matches phone numbers digit-for-digit, so
 * "98765 43210", "+91 9876543210" and "9876543210" find the same supplier.
 */
export function matchesReportSearch(row: Pick<SupplierReportRow, 'name' | 'phone' | 'email' | 'gstin' | 'address'>, query: string): boolean {
    const q = squash(query);
    if (!q) return true;
    if ([row.name, row.phone, row.email, row.gstin, row.address].some(f => squash(f).includes(q))) return true;
    if (!/^[\d\s+\-().]+$/.test(query)) return false;
    const digits = query.replace(/\D/g, '');
    return digits.length >= 3 && row.phone.replace(/\D/g, '').includes(digits);
}

export interface SupplierReportTotals {
    suppliers: number;
    transporters: number;
    poCount: number;
    billCount: number;
    paymentCount: number;
    unpaidBills: number | null;
    invoiced: number;
    paid: number;
    debitNotes: number;
    opening: number;
    closing: number;
    overdueReminders: number;
    overdueAmount: number;
}

export function totalSupplierReport(rows: SupplierReportRow[]): SupplierReportTotals {
    const t: SupplierReportTotals = {
        suppliers: 0, transporters: 0, poCount: 0, billCount: 0, paymentCount: 0, unpaidBills: 0,
        invoiced: 0, paid: 0, debitNotes: 0, opening: 0, closing: 0, overdueReminders: 0, overdueAmount: 0,
    };
    for (const r of rows) {
        if (r.isTransporter) t.transporters++; else t.suppliers++;
        t.poCount += r.poCount; t.billCount += r.billCount; t.paymentCount += r.paymentCount;
        t.unpaidBills = t.unpaidBills === null || r.unpaidBills === null ? null : t.unpaidBills + r.unpaidBills;
        t.invoiced += r.invoiced; t.paid += r.paid; t.debitNotes += r.debitNotes;
        t.opening += r.opening; t.closing += r.closing;
        t.overdueReminders += r.overdueReminders; t.overdueAmount += r.overdueAmount;
    }
    for (const k of ['invoiced', 'paid', 'debitNotes', 'opening', 'closing', 'overdueAmount'] as const) t[k] = r2(t[k]);
    return t;
}
