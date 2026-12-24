import { useState } from 'react';
import { useTranslation } from 'react-i18next';
import { Loader2, LocateFixed } from 'lucide-react';
import { acquireFix, type GeoFix, type LocationIssue } from '../../services/fieldSalesService';

/** "Fetch location" for a shop: shows what was captured before it is saved. */
export function LocationField({ fix, onChange }: { fix: GeoFix | null; onChange: (fix: GeoFix) => void }) {
    const { t } = useTranslation();
    const [busy, setBusy] = useState(false);
    const [issue, setIssue] = useState<LocationIssue | null>(null);
    const fetchFix = async () => {
        setBusy(true);
        const r = await acquireFix();
        setBusy(false);
        setIssue(r.issue);
        if (r.fix) onChange(r.fix);
    };
    return (
        <div className="fs-field">
            <span>{t('fieldSales.location.label')}</span>
            <div className="fs-actions">
                <button type="button" className="btn btn-secondary fs-btn-sm" disabled={busy} onClick={fetchFix}>
                    {busy ? <Loader2 size={14} className="fs-spin" /> : <LocateFixed size={14} />}
                    {t(`fieldSales.location.${busy ? 'fetching' : fix ? 'refetch' : 'fetch'}`)}
                </button>
                {fix && <span className="fs-muted">{t('fieldSales.location.captured', { lat: fix.lat.toFixed(5), lng: fix.lng.toFixed(5), accuracy: fix.accuracy ?? '?' })}</span>}
            </div>
            {issue && <p className="fs-hint" role="alert">{t(`fieldSales.location.${issue}`)}</p>}
        </div>
    );
}
