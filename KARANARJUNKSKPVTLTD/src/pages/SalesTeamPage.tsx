// Sales Team: the business owner's / analyst's view of their own field-sales
// team. Only this tenant's reps and records are ever queried (tenant-scoped
// collections + firestore.rules). Paid add-on: gated by the `fieldSales` plan
// feature group (see utils/subscriptionCatalog.ts).
import { useEffect, useMemo, useState } from 'react';
import { useTranslation } from 'react-i18next';
import { Check, Download, X, Loader2 } from 'lucide-react';
import { db } from '../firebase';
import { useAuth } from '../contexts/AuthContext';
import { useToast } from '../contexts/ToastContext';
import { useHashTab } from '../hooks/useHashTab';
import { useLiveQuery } from '../hooks/useLiveQuery';
import { fmtINR } from '../utils/gstCalculator';
import {
    ATTENDANCE_STATUSES, FS_COLLECTIONS, dateKeysBetween, downloadCsv, fetchReps, fmtDateKey, fmtTime,
    istDateKey, istDaysAgo, istMonthStart, markAttendance, reassignLead, reviewExpense,
    sessionDistanceKm, sessionEndMs, sessionStartMs, subscribeTeam, subscribeTeamLeads, visitMs,
    type AttendanceStatus, type DaySession, type Rep, type SalesAttendance, type SalesExpense,
    type SalesLead, type SalesVisit,
} from '../services/fieldSalesService';
import { useSalesTargets } from '../hooks/useSalesTargets';
import { NO_TARGET } from '../utils/salesTargets';
import { DailySessions, SessionStops } from '../components/fieldSales/DailySessions';
import { AttendanceSelect, VisitList } from './FieldSalesPage';
import './FieldSales.css';

const TABS = ['overview', 'days', 'visits', 'leads', 'expenses', 'attendance'] as const;
type Tab = typeof TABS[number];
type Period = 'today' | '7d' | '30d' | 'month' | 'custom';

const ATT_CODE: Record<AttendanceStatus, string> = { present: 'P', half_day: 'H', leave: 'L', week_off: 'W', holiday: 'HO' };

export default function SalesTeamPage() {
    const { t } = useTranslation();
    const { tenantId, currentUser, userName } = useAuth();
    const { showToast } = useToast();
    const [tab, setTab] = useHashTab(TABS, 'overview', 'fiinny-tab-sales-team');

    const today = istDateKey();
    const [period, setPeriod] = useState<Period>('7d');
    const [customFrom, setCustomFrom] = useState(istDaysAgo(6));
    const [customTo, setCustomTo] = useState(today);
    const [from, to] = useMemo<[string, string]>(() => {
        switch (period) {
            case 'today': return [today, today];
            case '7d': return [istDaysAgo(6), today];
            case '30d': return [istDaysAgo(29), today];
            case 'month': return [istMonthStart(), today];
            default: return customFrom <= customTo ? [customFrom, customTo] : [customTo, customFrom];
        }
    }, [period, customFrom, customTo, today]);
    const [repId, setRepId] = useState<string>('');
    const rep = repId || null;

    const [reps, setReps] = useState<Rep[]>([]);
    const [repsError, setRepsError] = useState(false);
    useEffect(() => {
        if (!tenantId) return;
        let cancelled = false;
        fetchReps(db, tenantId)
            .then(r => { if (!cancelled) setReps(r); })
            .catch(() => { if (!cancelled) setRepsError(true); });
        return () => { cancelled = true; };
    }, [tenantId]);

    const sub = <T extends { dateKey: string },>(coll: typeof FS_COLLECTIONS[keyof typeof FS_COLLECTIONS]) =>
        (ok: (r: T[]) => void, fail: (e: Error) => void) => (tenantId ? subscribeTeam<T>(db, tenantId, coll, from, to, rep, ok, fail) : null);
    const sessions = useLiveQuery<DaySession>(sub<DaySession>(FS_COLLECTIONS.sessions), [tenantId, from, to, rep]);
    const visits = useLiveQuery<SalesVisit>(sub<SalesVisit>(FS_COLLECTIONS.visits), [tenantId, from, to, rep]);
    const expenses = useLiveQuery<SalesExpense>(sub<SalesExpense>(FS_COLLECTIONS.expenses), [tenantId, from, to, rep]);
    const attendance = useLiveQuery<SalesAttendance>(sub<SalesAttendance>(FS_COLLECTIONS.attendance), [tenantId, from, to, rep]);
    const leads = useLiveQuery<SalesLead>((ok, fail) => (tenantId ? subscribeTeamLeads(db, tenantId, rep, ok, fail) : null), [tenantId, rep]);

    // Targets of the month the period ends in, live from the Sales Target page.
    const { targets } = useSalesTargets(tenantId, to.slice(0, 7));

    const me = { uid: currentUser?.uid ?? '', name: userName || currentUser?.email || '' };
    const fail = (e: unknown) => { console.error('[SalesTeam]', e); showToast(t('fieldSales.errors.saveFailed'), 'error'); };
    const loadError = repsError || sessions.error || visits.error || expenses.error || attendance.error || leads.error;
    const loading = sessions.loading || visits.loading;

    // Reps shown: everyone in the team (or the one selected), plus anyone with
    // records in range who has since left the sales role.
    const shownReps = useMemo(() => {
        const known = new Map(reps.map(r => [r.uid, r.name]));
        for (const row of [...sessions.rows, ...visits.rows, ...expenses.rows, ...attendance.rows]) {
            if (!known.has(row.salesExecutiveId)) known.set(row.salesExecutiveId, row.salesExecutiveName || row.salesExecutiveId);
        }
        return [...known.entries()].map(([uid, name]) => ({ uid, name }))
            .filter(r => !rep || r.uid === rep)
            .sort((a, b) => a.name.localeCompare(b.name));
    }, [reps, sessions.rows, visits.rows, expenses.rows, attendance.rows, rep]);

    const summary = useMemo(() => shownReps.map(r => {
        const s = sessions.rows.filter(x => x.salesExecutiveId === r.uid);
        const v = visits.rows.filter(x => x.salesExecutiveId === r.uid);
        const e = expenses.rows.filter(x => x.salesExecutiveId === r.uid);
        const a = attendance.rows.filter(x => x.salesExecutiveId === r.uid);
        const open = s.find(x => x.dateKey === today && x.status === 'open');
        return {
            ...r,
            open: !!open,
            days: new Set(s.map(x => x.dateKey)).size,
            present: a.filter(x => x.status === 'present').length,
            halfDays: a.filter(x => x.status === 'half_day').length,
            leave: a.filter(x => x.status === 'leave').length,
            target: targets[r.uid] ?? NO_TARGET,
            visits: v.length,
            customers: new Set(v.filter(x => x.partyType === 'customer').map(x => x.partyId)).size,
            km: Math.round(s.reduce((sum, x) => sum + (sessionDistanceKm(x, visits.rows) ?? 0), 0) * 10) / 10,
            orders: v.reduce((a, x) => a + (x.orderValue ?? 0), 0),
            collected: v.reduce((a, x) => a + (x.collectedAmount ?? 0), 0),
            leads: leads.rows.filter(x => x.salesExecutiveId === r.uid && x.active).length,
            claimed: e.reduce((a, x) => a + x.amount, 0),
            pending: e.filter(x => x.status === 'pending').reduce((a, x) => a + x.amount, 0),
        };
    }), [shownReps, sessions.rows, visits.rows, expenses.rows, attendance.rows, leads.rows, targets, today]);

    const rangeLabel = `${from}_${to}`;
    const exportCsv = () => {
        switch (tab as Tab) {
            case 'overview':
                return downloadCsv(`sales-team_${rangeLabel}.csv`,
                    ['Rep', 'Days worked', 'Present', 'Half days', 'Leave', 'Visits', 'Customers visited', 'Distance km', 'Orders', 'Collected', 'Active leads', 'Expenses claimed', 'Expenses pending', 'Invoice target', 'Payment target'],
                    summary.map(r => [r.name, r.days, r.present, r.halfDays, r.leave, r.visits, r.customers, r.km, r.orders, r.collected, r.leads, r.claimed, r.pending, r.target.invoice, r.target.payment]));
            case 'days':
                return downloadCsv(`sales-days_${rangeLabel}.csv`,
                    ['Date', 'Rep', 'Start', 'End', 'Status', 'Visits', 'Distance km', 'Start lat', 'Start lng', 'End lat', 'End lng'],
                    sessions.rows.map(s => [s.dateKey, s.salesExecutiveName, fmtTime(sessionStartMs(s)), fmtTime(sessionEndMs(s)), s.status,
                        s.visitCount ?? 0, sessionDistanceKm(s, visits.rows) ?? '', s.startLocation?.lat, s.startLocation?.lng, s.endLocation?.lat, s.endLocation?.lng]));
            case 'visits':
                return downloadCsv(`sales-visits_${rangeLabel}.csv`,
                    ['Date', 'Time', 'Rep', 'Party', 'Type', 'Purpose', 'Lead status', 'Order', 'Collected', 'Follow-up', 'Notes', 'Lat', 'Lng'],
                    visits.rows.map(v => [v.dateKey, fmtTime(visitMs(v)), v.salesExecutiveName, v.partyName, v.partyType, v.purpose,
                        v.leadStatus ?? '', v.orderValue ?? '', v.collectedAmount ?? '', v.followUpDate ?? '', v.notes, v.location?.lat, v.location?.lng]));
            case 'leads':
                return downloadCsv('sales-leads.csv',
                    ['Lead', 'Contact', 'Phone', 'Area', 'Status', 'Rep', 'Active', 'Notes'],
                    leads.rows.map(l => [l.name, l.contactPerson, l.phone, l.area, l.status, l.salesExecutiveName, l.active ? 'yes' : 'no', l.notes]));
            case 'expenses':
                return downloadCsv(`sales-expenses_${rangeLabel}.csv`,
                    ['Date', 'Rep', 'Category', 'Amount', 'Status', 'Note', 'Review note'],
                    expenses.rows.map(x => [x.dateKey, x.salesExecutiveName, x.category, x.amount, x.status, x.note, x.reviewNote ?? '']));
            case 'attendance':
                return downloadCsv(`sales-attendance_${rangeLabel}.csv`,
                    ['Date', 'Rep', 'Status', 'Note'],
                    attendance.rows.map(a => [a.dateKey, a.salesExecutiveName, a.status, a.note ?? '']));
        }
    };

    return (
        <div className="fs-page fs-page--wide animate-fade-in">
            <header className="fs-head">
                <div>
                    <h1 className="fs-title">{t('fieldSales.team.title')}</h1>
                    <p className="fs-sub">{t('fieldSales.team.subtitle')}</p>
                </div>
                <button type="button" className="btn btn-secondary" onClick={exportCsv}>
                    <Download size={16} /> {t('fieldSales.team.exportCsv')}
                </button>
            </header>

            <div className="fs-filters">
                <label className="fs-field">
                    <span>{t('fieldSales.team.period')}</span>
                    <select className="fs-input" value={period} onChange={e => setPeriod(e.target.value as Period)}>
                        {(['today', '7d', '30d', 'month', 'custom'] as const).map(p => <option key={p} value={p}>{t(`fieldSales.period.${p}`)}</option>)}
                    </select>
                </label>
                {period === 'custom' && (
                    <>
                        <label className="fs-field">
                            <span>{t('fieldSales.team.from')}</span>
                            <input className="fs-input" type="date" max={today} value={customFrom} onChange={e => e.target.value && setCustomFrom(e.target.value)} />
                        </label>
                        <label className="fs-field">
                            <span>{t('fieldSales.team.to')}</span>
                            <input className="fs-input" type="date" max={today} value={customTo} onChange={e => e.target.value && setCustomTo(e.target.value)} />
                        </label>
                    </>
                )}
                <label className="fs-field">
                    <span>{t('fieldSales.team.rep')}</span>
                    <select className="fs-input" value={repId} onChange={e => setRepId(e.target.value)}>
                        <option value="">{t('fieldSales.team.allReps')}</option>
                        {reps.map(r => <option key={r.uid} value={r.uid}>{r.name}</option>)}
                    </select>
                </label>
            </div>

            {loadError && <div className="fs-alert" role="alert">{t('fieldSales.errors.loadFailed')}</div>}
            {!loading && reps.length === 0 && !repsError && <div className="fs-hint fs-card">{t('fieldSales.team.noReps')}</div>}

            <nav className="fs-tabs" aria-label={t('fieldSales.team.title')}>
                {TABS.map(id => (
                    <button key={id} type="button" className={`fs-tab ${tab === id ? 'is-active' : ''}`} onClick={() => setTab(id as Tab)}>
                        {t(`fieldSales.team.tabs.${id}`)}
                        {id === 'expenses' && expenses.rows.some(x => x.status === 'pending') && (
                            <span className="fs-badge">{expenses.rows.filter(x => x.status === 'pending').length}</span>
                        )}
                    </button>
                ))}
            </nav>

            {loading && <div className="fs-empty"><Loader2 size={18} className="fs-spin" /></div>}

            {!loading && tab === 'overview' && (
                <div className="fs-table-wrap fs-card">
                    <table className="fs-table">
                        <thead>
                            <tr>
                                <th>{t('fieldSales.team.rep')}</th>
                                <th>{t('fieldSales.team.col.days')}</th>
                                <th>{t('fieldSales.tabs.attendance')}</th>
                                <th>{t('fieldSales.team.col.visits')}</th>
                                <th>{t('fieldSales.team.col.customers')}</th>
                                <th>{t('fieldSales.team.col.km')}</th>
                                <th>{t('fieldSales.team.col.orders')}</th>
                                <th>{t('fieldSales.team.col.collected')}</th>
                                <th>{t('fieldSales.team.col.leads')}</th>
                                <th>{t('fieldSales.team.col.expenses')}</th>
                                <th>{t('fieldSales.target.title')}</th>
                            </tr>
                        </thead>
                        <tbody>
                            {summary.length === 0 && <tr><td colSpan={11} className="fs-empty">{t('fieldSales.team.noData')}</td></tr>}
                            {summary.map(r => (
                                <tr key={r.uid}>
                                    <td>
                                        <button type="button" className="fs-link" onClick={() => setRepId(r.uid)}>{r.name}</button>
                                        {r.open && <span className="fs-chip fs-chip--live"><span className="fs-dot fs-dot--live" />{t('fieldSales.team.onField')}</span>}
                                    </td>
                                    <td>{r.days}</td>
                                    <td>{t('fieldSales.attendance.counts', { present: r.present, half: r.halfDays, leave: r.leave })}</td>
                                    <td>{r.visits}</td>
                                    <td>{r.customers}</td>
                                    <td>{r.km}</td>
                                    <td>{fmtINR(r.orders)}</td>
                                    <td>{fmtINR(r.collected)}</td>
                                    <td>{r.leads}</td>
                                    <td>{fmtINR(r.claimed)}{r.pending > 0 && <div className="fs-muted">{t('fieldSales.team.pendingAmt', { amount: fmtINR(r.pending) })}</div>}</td>
                                    <td>
                                        {t('fieldSales.target.invoiceShort')} {r.target.invoice ? fmtINR(r.target.invoice) : '—'}
                                        <div>{t('fieldSales.target.paymentShort')} {r.target.payment ? fmtINR(r.target.payment) : '—'}</div>
                                    </td>
                                </tr>
                            ))}
                        </tbody>
                    </table>
                </div>
            )}

            {!loading && tab === 'days' && (
                <DailySessions sessions={sessions.rows} visits={visits.rows} leads={leads.rows} showRep />
            )}

            {!loading && tab === 'visits' && (
                <div className="fs-card">
                    {visits.rows.length === 0
                        ? <p className="fs-empty">{t('fieldSales.team.noData')}</p>
                        : dateKeysBetween(from, to).reverse()
                            .filter(d => visits.rows.some(v => v.dateKey === d))
                            .map(d => (
                                <div key={d} className="fs-day-group">
                                    <h3 className="fs-label">{fmtDateKey(d)}</h3>
                                    <VisitList visits={visits.rows.filter(v => v.dateKey === d).sort((a, b) => visitMs(b) - visitMs(a))} showRep />
                                </div>
                            ))}
                </div>
            )}

            {!loading && tab === 'leads' && (
                <div className="fs-table-wrap fs-card">
                    <table className="fs-table">
                        <thead>
                            <tr>
                                <th>{t('fieldSales.leads.name')}</th>
                                <th>{t('fieldSales.leads.contact')}</th>
                                <th>{t('fieldSales.leads.area')}</th>
                                <th>{t('fieldSales.leads.status')}</th>
                                <th>{t('fieldSales.team.rep')}</th>
                            </tr>
                        </thead>
                        <tbody>
                            {leads.rows.length === 0 && <tr><td colSpan={5} className="fs-empty">{t('fieldSales.team.noData')}</td></tr>}
                            {leads.rows.map(l => (
                                <tr key={l.id} className={l.active ? '' : 'fs-row-muted'}>
                                    <td>{l.name}{!l.active && <div className="fs-muted">{t('fieldSales.team.archived')}</div>}</td>
                                    <td>{[l.contactPerson, l.phone].filter(Boolean).join(' · ') || '—'}</td>
                                    <td>{l.area || '—'}</td>
                                    <td><span className={`fs-chip fs-chip--lead-${l.status}`}>{t(`fieldSales.leadStatus.${l.status}`)}</span></td>
                                    <td>
                                        <select
                                            className="fs-input fs-input--sm"
                                            value={l.salesExecutiveId}
                                            aria-label={t('fieldSales.team.reassign')}
                                            onChange={e => {
                                                const to = reps.find(r => r.uid === e.target.value);
                                                if (tenantId && to) reassignLead(db, tenantId, l.id, to).catch(fail);
                                            }}
                                        >
                                            {!reps.some(r => r.uid === l.salesExecutiveId) && <option value={l.salesExecutiveId}>{l.salesExecutiveName}</option>}
                                            {reps.map(r => <option key={r.uid} value={r.uid}>{r.name}</option>)}
                                        </select>
                                    </td>
                                </tr>
                            ))}
                        </tbody>
                    </table>
                </div>
            )}

            {!loading && tab === 'expenses' && (
                <div className="fs-table-wrap fs-card">
                    <table className="fs-table">
                        <thead>
                            <tr>
                                <th>{t('fieldSales.team.col.date')}</th>
                                <th>{t('fieldSales.team.rep')}</th>
                                <th>{t('fieldSales.expenses.category')}</th>
                                <th>{t('fieldSales.expenses.amount')}</th>
                                <th>{t('fieldSales.expenses.note')}</th>
                                <th>{t('fieldSales.team.col.status')}</th>
                            </tr>
                        </thead>
                        <tbody>
                            {expenses.rows.length === 0 && <tr><td colSpan={6} className="fs-empty">{t('fieldSales.team.noData')}</td></tr>}
                            {expenses.rows.map(x => (
                                <tr key={x.id}>
                                    <td>{fmtDateKey(x.dateKey)}</td>
                                    <td>{x.salesExecutiveName}</td>
                                    <td>{t(`fieldSales.expenseCategory.${x.category}`)}</td>
                                    <td>{fmtINR(x.amount)}</td>
                                    <td>{x.note || '—'}</td>
                                    <td>
                                        {x.status === 'pending' ? (
                                            <div className="fs-actions">
                                                <button type="button" className="btn btn-primary fs-btn-sm"
                                                    onClick={() => tenantId && reviewExpense(db, tenantId, x.id, 'approved', me).catch(fail)}>
                                                    <Check size={14} /> {t('fieldSales.team.approve')}
                                                </button>
                                                <button type="button" className="btn btn-secondary fs-btn-sm"
                                                    onClick={() => {
                                                        const note = window.prompt(t('fieldSales.team.rejectReason')) ?? null;
                                                        if (note !== null && tenantId) reviewExpense(db, tenantId, x.id, 'rejected', me, note).catch(fail);
                                                    }}>
                                                    <X size={14} /> {t('fieldSales.team.reject')}
                                                </button>
                                            </div>
                                        ) : (
                                            <span className={`fs-chip fs-chip--${x.status}`}>{t(`fieldSales.expenses.${x.status}`)}</span>
                                        )}
                                    </td>
                                </tr>
                            ))}
                        </tbody>
                    </table>
                </div>
            )}

            {!loading && tab === 'attendance' && (
                <AttendanceGrid reps={shownReps} rows={attendance.rows} sessions={sessions.rows} visits={visits.rows}
                    from={from} to={to} editorUid={me.uid} onError={fail} />
            )}
        </div>
    );
}

function AttendanceGrid({ reps, rows, sessions, visits, from, to, editorUid, onError }: {
    reps: Rep[]; rows: SalesAttendance[]; sessions: DaySession[]; visits: SalesVisit[]; editorUid: string; from: string; to: string; onError: (e: unknown) => void;
}) {
    const { t } = useTranslation();
    const { tenantId } = useAuth();
    const days = dateKeysBetween(from, to).slice(-31);
    const byKey = new Map(rows.map(r => [`${r.salesExecutiveId}_${r.dateKey}`, r]));
    const mark = (r: Rep, d: string, s: AttendanceStatus) => {
        if (tenantId) markAttendance(db, tenantId, r, d, s, editorUid).catch(onError);
    };
    return (
        <div className="fs-stack">
        <div className="fs-table-wrap fs-card">
            <table className="fs-table fs-att-grid">
                <thead>
                    <tr>
                        <th>{t('fieldSales.team.rep')}</th>
                        {days.map(d => <th key={d}>{d.slice(8)}</th>)}
                    </tr>
                </thead>
                <tbody>
                    {reps.length === 0 && <tr><td colSpan={days.length + 1} className="fs-empty">{t('fieldSales.team.noData')}</td></tr>}
                    {reps.map(r => (
                        <tr key={r.uid}>
                            <td>{r.name}</td>
                            {days.map(d => {
                                const row = byKey.get(`${r.uid}_${d}`);
                                return (
                                    <td key={d}>
                                        <select
                                            className={`fs-att-cell fs-att--${row?.status ?? 'none'}`}
                                            value={row?.status ?? ''}
                                            title={`${r.name} · ${fmtDateKey(d)}`}
                                            aria-label={`${r.name} ${fmtDateKey(d)}`}
                                            onChange={e => e.target.value && mark(r, d, e.target.value as AttendanceStatus)}
                                        >
                                            <option value="">–</option>
                                            {ATTENDANCE_STATUSES.map(s => <option key={s} value={s}>{ATT_CODE[s]}</option>)}
                                        </select>
                                    </td>
                                );
                            })}
                        </tr>
                    ))}
                </tbody>
            </table>
            <p className="fs-hint">
                {ATTENDANCE_STATUSES.map(s => `${ATT_CODE[s]} = ${t(`fieldSales.attendance.${s}`)}`).join(' · ')}
            </p>
        </div>
            {[...days].reverse().map(d => {
                const count = (s: AttendanceStatus) => rows.filter(r => r.dateKey === d && r.status === s).length;
                return (
                    <details key={d} className="fs-card">
                        <summary className="fs-row-between">
                            <strong>{fmtDateKey(d)}</strong>
                            <span className="fs-muted">{t('fieldSales.attendance.counts', { present: count('present'), half: count('half_day'), leave: count('leave') })}</span>
                        </summary>
                        <ul className="fs-att-list">
                            {reps.map(r => (
                                <li key={r.uid}>
                                    <div className="fs-row-between">
                                        <span className="fs-strong">{r.name}</span>
                                        <AttendanceSelect status={byKey.get(`${r.uid}_${d}`)?.status ?? null} label={`${r.name} ${fmtDateKey(d)}`}
                                            onChange={s => mark(r, d, s)} />
                                    </div>
                                    <SessionStops
                                        sessions={sessions.filter(s => s.dateKey === d && s.salesExecutiveId === r.uid)}
                                        visits={visits.filter(v => v.dateKey === d && v.salesExecutiveId === r.uid)} />
                                </li>
                            ))}
                        </ul>
                    </details>
                );
            })}
        </div>
    );
}
