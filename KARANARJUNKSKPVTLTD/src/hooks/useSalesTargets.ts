import { useMemo } from 'react';
import { collection, onSnapshot, query, where } from 'firebase/firestore';
import { db } from '../firebase';
import { useLiveQuery } from './useLiveQuery';
import { previousMonth, resolveTargets, type SalesTargetDoc } from '../utils/salesTargets';

/**
 * Live targets in force in `month`, by rep uid. Every page that shows a target
 * uses this, so an edit on the admin page reaches them all at once.
 */
export function useSalesTargets(tenantId: string | null | undefined, month: string) {
    const { rows, loading, error } = useLiveQuery<SalesTargetDoc>((ok, fail) => (tenantId
        ? onSnapshot(
            query(collection(db, 'tenants', tenantId, 'salesTargets'), where('month', 'in', [month, previousMonth(month)])),
            snap => ok(snap.docs.map(d => d.data() as SalesTargetDoc)), fail)
        : null), [tenantId, month]);
    const targets = useMemo(() => resolveTargets(rows, month), [rows, month]);
    return { targets, loading, error };
}
