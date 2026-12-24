// Monthly sales targets, resolved one way for every page that shows them.
//
// A target is stored per rep per month: tenants/{tid}/salesTargets/{uid}_{YYYY-MM}.
// A month with no target of its own carries the previous month's forward. The
// admin editor always showed that carried value, but the rep's page and Team
// Performance read only the exact month and showed "no target", so the same rep
// had two different targets depending on the page.

export interface SalesTargetDoc {
    userId: string;
    month: string;
    invoiceTarget?: number | string | null;
    paymentTarget?: number | string | null;
}

export interface ResolvedTarget {
    invoice: number;
    payment: number;
    /** The month has a target of its own. */
    hasDoc: boolean;
    /** Month the values were carried from, or '' when they are this month's. */
    carriedFrom: string;
}

export const NO_TARGET: ResolvedTarget = { invoice: 0, payment: 0, hasDoc: false, carriedFrom: '' };

export function previousMonth(ym: string): string {
    const [y, m] = ym.split('-').map(Number);
    return m === 1 ? `${y - 1}-12` : `${y}-${String(m - 1).padStart(2, '0')}`;
}

/** A target as typed or stored; blank, negative or invalid means none (0). */
export function toTarget(value: unknown): number {
    const n = Number(value ?? 0);
    return Number.isFinite(n) && n > 0 ? n : 0;
}

/** Targets in force in `month`, by rep uid. */
export function resolveTargets(docs: SalesTargetDoc[], month: string): Record<string, ResolvedTarget> {
    const prev = previousMonth(month);
    const out: Record<string, ResolvedTarget> = {};
    for (const d of docs) {
        if (d.month !== month && d.month !== prev) continue;
        const own = d.month === month;
        if (!own && out[d.userId]?.hasDoc) continue;
        out[d.userId] = {
            invoice: toTarget(d.invoiceTarget), payment: toTarget(d.paymentTarget),
            hasDoc: own, carriedFrom: own ? '' : prev,
        };
    }
    return out;
}
