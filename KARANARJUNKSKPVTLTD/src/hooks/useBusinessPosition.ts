import { useMemo } from 'react';
import { useAnalyticsCollection } from './useAnalyticsCollection';

export function useBusinessPosition(tenantId: string | null | undefined) {
    const suppliers = useAnalyticsCollection(tenantId, 'suppliers');
    const retailers = useAnalyticsCollection(tenantId, 'retailers');
    const products = useAnalyticsCollection(tenantId, 'products');
    const figures = useMemo(() => {
        const supplierOutstanding = suppliers.docs.reduce((sum, doc) => sum + (Number(doc.data().outstandingBalance) || 0), 0);
        const retailerOutstanding = retailers.docs.reduce((sum, doc) => {
            const d = doc.data();
            return sum + Math.max(0, (Number(d.totalSales) || 0) - (Number(d.totalPaid) || 0));
        }, 0);
        const inventoryValue = products.docs.reduce((sum, doc) => {
            const d = doc.data();
            return sum + (Number(d.loosePieces) || 0) * (Number(d.sellingPrice) || 0);
        }, 0);
        return {
            supplierOutstanding, retailerOutstanding, inventoryValue,
            netPosition: retailerOutstanding + inventoryValue - supplierOutstanding,
        };
    }, [suppliers.docs, retailers.docs, products.docs]);

    return {
        suppliers,
        figures,
        loading: suppliers.loading || retailers.loading || products.loading,
        error: suppliers.error || retailers.error || products.error,
    };
}
