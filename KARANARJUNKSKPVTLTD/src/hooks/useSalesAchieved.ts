import { useEffect, useMemo, useState } from 'react';
import { onSnapshot } from 'firebase/firestore';
import { db } from '../firebase';
import { getTenantCollection } from '../utils/tenantPath';
import { useAnalyticsCollection } from './useAnalyticsCollection';
import { invoicedByRetailer, paidInMonth, repCustomerIds, type PaymentRecord, type RepScope, type ScopeRetailer } from '../utils/salesAchieved';

type PaymentState = { key: string; rows: Map<string, PaymentRecord[]>; failed: boolean; denied: boolean };
const none = new Map<string, number>();

/**
 * Live sales and payments of the customers these reps look after, by retailer.
 * Changing the month reads nothing again. `paymentsDenied` means the rules do
 * not let this user read customers' payments.
 */
export function useSalesAchieved(tenantId: string | null | undefined, month: string, reps: RepScope[] | null) {
    const retailerDocs = useAnalyticsCollection(tenantId, 'retailers');
    const orders = useAnalyticsCollection(tenantId, 'salesOrders');
    const retailers = useMemo(
        () => retailerDocs.docs.map(d => ({ ...d.data(), id: d.id }) as ScopeRetailer & Record<string, unknown>), [retailerDocs.docs]);

    const ready = Boolean(tenantId && reps && !retailerDocs.loading);
    const key = useMemo(() => {
        if (!ready || !reps) return '';
        const ids = new Set(reps.flatMap(r => [...repCustomerIds(r, retailers)]));
        return JSON.stringify([tenantId, [...ids].sort()]);
    }, [ready, tenantId, reps, retailers]);

    const [state, setState] = useState<PaymentState>();
    useEffect(() => {
        if (!key || !tenantId) return;
        const [, ids]: [string, string[]] = JSON.parse(key);
        const rows = new Map<string, PaymentRecord[]>();
        let active = true;
        const stop = ids.map(id => onSnapshot(getTenantCollection(db, tenantId, 'retailers', id, 'payments'), snap => {
            if (!active) return;
            rows.set(id, snap.docs.map(d => d.data()));
            if (rows.size === ids.length) setState({ key, rows: new Map(rows), failed: false, denied: false });
        }, error => {
            if (active) setState({ key, rows: new Map(), failed: true, denied: error.code === 'permission-denied' });
        }));
        return () => { active = false; stop.forEach(off => off()); };
    }, [key, tenantId]);
    const payments = useMemo<PaymentState | undefined>(() => {
        if (key && JSON.parse(key)[1].length === 0) return { key, rows: new Map(), failed: false, denied: false };
        return key && state?.key === key ? state : undefined;
    }, [key, state]);

    const invoiced = useMemo(() => invoicedByRetailer(orders.docs.map(d => ({ id: d.id, data: d.data() })), month), [orders.docs, month]);
    const paid = useMemo(() => (payments
        ? new Map([...payments.rows].map(([id, rows]) => [id, paidInMonth(rows, month)]))
        : none), [payments, month]);

    return {
        retailers, invoiced, paid,
        invoicesLoading: !ready || orders.loading,
        paymentsLoading: !ready || !payments,
        invoicesFailed: Boolean(retailerDocs.error || orders.error),
        paymentsFailed: Boolean(retailerDocs.error || (payments?.failed && !payments.denied)),
        paymentsDenied: Boolean(payments?.denied),
    };
}
