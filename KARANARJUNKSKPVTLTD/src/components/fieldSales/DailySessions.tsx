import { lazy, Suspense, useState } from 'react';
import { useTranslation } from 'react-i18next';
import { Loader2, Navigation } from 'lucide-react';
import {
    fmtDateKey, fmtTime, mapsRouteUrl, routeLine, sessionDistanceKm, sessionEndMs, sessionPath, sessionStartMs, sessionStops,
    visitMs, type DaySession, type SalesLead, type SalesVisit,
} from '../../services/fieldSalesService';
import { VisitList } from '../../pages/FieldSalesPage';
import type { MapPin } from './RouteMap';

const RouteMap = lazy(() => import('./RouteMap'));

const storeCount = (stops: SalesVisit[]) => new Set(stops.map(v => v.partyId ?? v.partyName)).size;

/** Day sessions, newest first; opening one shows its shops, map and route. */
export function DailySessions({ sessions, visits, leads, showRep = false }: {
    sessions: DaySession[]; visits: SalesVisit[]; leads: SalesLead[]; showRep?: boolean;
}) {
    const { t } = useTranslation();
    const [openId, setOpenId] = useState<string | null>(null);
    if (sessions.length === 0) return <p className="fs-empty">{t('fieldSales.history.empty')}</p>;
    const rows = [...sessions].sort((a, b) => b.dateKey.localeCompare(a.dateKey) || sessionStartMs(b) - sessionStartMs(a));
    return (
        <div className="fs-list">
            {rows.map(s => {
                const stops = sessionStops(s, visits);
                const km = sessionDistanceKm(s, visits);
                const isOpen = openId === s.id;
                return (
                    <div key={s.id} className="fs-card fs-stack">
                        <div className="fs-lead">
                            <div>
                                <div className="fs-strong">
                                    {fmtDateKey(s.dateKey)}{showRep && <> · {s.salesExecutiveName}</>}
                                    {s.status === 'open' && <span className="fs-chip fs-chip--live">{t('fieldSales.history.open')}</span>}
                                </div>
                                <div className="fs-muted">
                                    {fmtTime(sessionStartMs(s))} – {s.status === 'open' ? '…' : fmtTime(sessionEndMs(s))}
                                    {' · '}{t('fieldSales.session.stores', { count: storeCount(stops) })}
                                    {km != null && <> · {km} km</>}
                                    {!s.startLocation && <> · {t('fieldSales.visit.noGps')}</>}
                                </div>
                            </div>
                            <button type="button" className="btn btn-secondary fs-btn-sm" aria-expanded={isOpen} onClick={() => setOpenId(isOpen ? null : s.id)}>
                                {t(`fieldSales.session.${isOpen ? 'hide' : 'details'}`)}
                            </button>
                        </div>
                        {isOpen && <SessionDetail session={s} stops={stops} added={leads.filter(l => l.sessionId === s.id)} />}
                    </div>
                );
            })}
            <p className="fs-hint">{t('fieldSales.session.hint')}</p>
        </div>
    );
}

function SessionDetail({ session, stops, added }: { session: DaySession; stops: SalesVisit[]; added: SalesLead[] }) {
    const { t } = useTranslation();
    const path = sessionPath(session, stops);
    const url = mapsRouteUrl(path);
    const pins: MapPin[] = [
        ...(session.startLocation ? [{ ...session.startLocation, label: 'S', title: `${t('fieldSales.session.start')} ${fmtTime(sessionStartMs(session))}`, kind: 'start' as const }] : []),
        ...stops.flatMap((v, i) => (v.location
            ? [{ ...v.location, label: String(i + 1), title: `${v.partyName} ${fmtTime(visitMs(v))}`, kind: 'stop' as const }] : [])),
        ...(session.endLocation ? [{ ...session.endLocation, label: 'E', title: `${t('fieldSales.session.end')} ${fmtTime(sessionEndMs(session))}`, kind: 'end' as const }] : []),
    ];
    return (
        <div className="fs-stack">
            {path.length === 0 ? <p className="fs-hint">{t('fieldSales.session.noMap')}</p> : (
                <Suspense fallback={<div className="fs-empty"><Loader2 size={18} className="fs-spin" /></div>}>
                    <RouteMap line={routeLine(path)} pins={pins} />
                </Suspense>
            )}
            {url && (
                <a className="fs-link" href={url} target="_blank" rel="noopener noreferrer"><Navigation size={14} /> {t('fieldSales.history.route')}</a>
            )}
            {stops.length === 0 ? <p className="fs-hint">{t('fieldSales.session.noStops')}</p> : <VisitList visits={stops} numbered />}
            {added.length > 0 && (
                <div>
                    <h3 className="fs-label">{t('fieldSales.session.storesAdded')}</h3>
                    <p className="fs-muted">{added.map(l => [l.name, l.area].filter(Boolean).join(', ')).join(' · ')}</p>
                </div>
            )}
        </div>
    );
}

/** One date's sessions in brief, for attendance: times, distance and shops. */
export function SessionStops({ sessions, visits }: { sessions: DaySession[]; visits: SalesVisit[] }) {
    const { t } = useTranslation();
    const line = (stops: SalesVisit[]) => (
        <ul className="fs-stops">{stops.map(v => <li key={v.id}><span>{fmtTime(visitMs(v))}</span> {[v.partyName, v.partyArea].filter(Boolean).join(', ')}</li>)}</ul>
    );
    const loose = visits.filter(v => !v.sessionId).sort((a, b) => visitMs(a) - visitMs(b));
    return (
        <>
            {[...sessions].sort((a, b) => sessionStartMs(a) - sessionStartMs(b)).map(s => {
                const stops = sessionStops(s, visits);
                return (
                    <div key={s.id} className="fs-muted">
                        {fmtTime(sessionStartMs(s))} – {s.status === 'open' ? t('fieldSales.history.open') : fmtTime(sessionEndMs(s))}
                        {' · '}{t('fieldSales.session.stores', { count: storeCount(stops) })}
                        {' · '}{sessionDistanceKm(s, visits) ?? 0} km
                        {line(stops)}
                    </div>
                );
            })}
            {loose.length > 0 && <div className="fs-muted">{t('fieldSales.session.noSession')}{line(loose)}</div>}
        </>
    );
}
