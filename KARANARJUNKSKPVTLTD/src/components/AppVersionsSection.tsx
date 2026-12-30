// App Versions section of the Super Admin console (/super-admin#app-versions):
// which build of the mobile app each person has on each phone. Built to stay
// light with many users: versions are counted by the server, people load a page
// at a time, and search asks for matching records only. Never writes.
import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react';
import { ArrowLeft, Loader2, RefreshCw, Search, Smartphone } from 'lucide-react';
import {
    collection, getCountFromServer, getDocs, limit, orderBy, query, startAfter, where,
    type QueryConstraint, type QueryDocumentSnapshot,
} from 'firebase/firestore';
import { db } from '../firebase';
import {
    ACTIVE_DAYS, APP_INSTALLS_COLLECTION, appName, byLastSeen, lastSeenText, newestByApp, versionLabel, type AppInstall,
} from '../utils/appInstalls';
import { BUILT_IN_ROLE_LABELS } from '../types/support';
import { StateBadge } from './InstallBits';
import './AppVersionsSection.css';

const PAGE_SIZE = 25;
const MAX_VERSIONS = 12;

interface VersionCount { app: string; release: string; label: string; commit: string; phones: number }
type View =
    | { kind: 'all' }
    | { kind: 'version'; release: string; label: string }
    | { kind: 'person'; userId: string; label: string }
    | { kind: 'search'; text: string };

const installs = () => collection(db, APP_INSTALLS_COLLECTION);
const toRow = (d: QueryDocumentSnapshot) => ({ ...d.data(), id: d.id }) as AppInstall;

/** Steps from each version to the next older one, reading one record per version. */
async function loadVersions(): Promise<VersionCount[]> {
    const since = new Date(Date.now() - ACTIVE_DAYS * 86_400_000);
    const found: Promise<VersionCount>[] = [];
    let last: string | null = null;
    while (found.length < MAX_VERSIONS) {
        const older: QueryConstraint[] = last ? [where('release', '<', last)] : [];
        const snap = await getDocs(query(installs(), ...older, orderBy('release', 'desc'), limit(1)));
        if (snap.empty) break;
        const row = toRow(snap.docs[0]);
        last = row.release;
        found.push(getCountFromServer(query(
            installs(), where('release', '==', row.release), where('lastSeenAt', '>=', since), orderBy('lastSeenAt', 'desc'),
        )).then(c => ({ app: row.app, release: row.release, label: versionLabel(row), commit: row.commit ?? '', phones: c.data().count })));
    }
    return Promise.all(found);
}

async function searchInstalls(text: string): Promise<AppInstall[]> {
    const q = text.trim().toLowerCase();
    const fields = q.includes('@') ? ['userEmail'] : ['searchName', 'searchBusiness', 'userEmail'];
    const snaps = await Promise.all(fields.map(f => getDocs(query(
        installs(), where(f, '>=', q), where(f, '<', `${q}\uf8ff`), limit(PAGE_SIZE)))));
    const rows = new Map(snaps.flatMap(s => s.docs).map(d => [d.id, toRow(d)]));
    return [...rows.values()].sort(byLastSeen);
}

export default function AppVersionsSection() {
    const [versions, setVersions] = useState<VersionCount[] | null>(null);
    const [versionsFailed, setVersionsFailed] = useState(false);
    const [view, setView] = useState<View>({ kind: 'all' });
    const [text, setText] = useState('');
    const [attempt, setAttempt] = useState(0);
    const [page, setPage] = useState<{ view: View; attempt: number; rows: AppInstall[]; last: QueryDocumentSnapshot | null; failed: boolean }>();
    const [loadingMore, setLoadingMore] = useState(false);

    useEffect(() => {
        let active = true;
        loadVersions()
            .then(v => { if (active) { setVersions(v); setVersionsFailed(false); } })
            .catch(e => { console.warn('[AppVersions] counts failed:', e); if (active) setVersionsFailed(true); });
        return () => { active = false; };
    }, [attempt]);

    const fetchPage = useCallback(async (v: View, after: QueryDocumentSnapshot | null) => {
        if (v.kind === 'search') return { rows: await searchInstalls(v.text), last: null };
        if (v.kind === 'person') {
            const snap = await getDocs(query(installs(), where('userId', '==', v.userId), limit(50)));
            return { rows: snap.docs.map(toRow).sort(byLastSeen), last: null };
        }
        const snap = await getDocs(query(
            installs(), ...(v.kind === 'version' ? [where('release', '==', v.release)] : []),
            orderBy('lastSeenAt', 'desc'), ...(after ? [startAfter(after)] : []), limit(PAGE_SIZE + 1),
        ));
        const docs = snap.docs.slice(0, PAGE_SIZE);
        return { rows: docs.map(toRow), last: snap.size > PAGE_SIZE ? docs[docs.length - 1] : null };
    }, []);

    useEffect(() => {
        let active = true;
        fetchPage(view, null)
            .then(p => { if (active) setPage({ view, attempt, ...p, failed: false }); })
            .catch(e => { console.warn('[AppVersions] list failed:', e); if (active) setPage({ view, attempt, rows: [], last: null, failed: true }); });
        return () => { active = false; };
    }, [view, attempt, fetchPage]);

    const current = page?.view === view && page.attempt === attempt ? page : undefined;
    const newest = useMemo(() => newestByApp(versions ?? []), [versions]);

    const loadMore = async () => {
        if (!current?.last || loadingMore) return;
        setLoadingMore(true);
        try {
            const next = await fetchPage(view, current.last);
            setPage(p => (p === current ? { ...current, rows: [...current.rows, ...next.rows], last: next.last } : p));
        } catch (e) {
            console.warn('[AppVersions] next page failed:', e);
            setPage(p => (p === current ? { ...current, failed: true } : p));
        } finally { setLoadingMore(false); }
    };

    const submit = (e: FormEvent) => {
        e.preventDefault();
        if (text.trim().length >= 2) setView({ kind: 'search', text: text.trim() });
    };
    const showAll = () => { setText(''); setView({ kind: 'all' }); };

    const heading = view.kind === 'all' ? 'All phones, last used first'
        : view.kind === 'version' ? `Phones on ${view.label}`
        : view.kind === 'person' ? `All phones of ${view.label}`
        : `Results for “${view.text}”`;

    return (
        <>
            <div className="av-head">
                <div>
                    <h1 className="av-title">App Versions</h1>
                    <p className="av-sub">
                        Which build of the mobile app each person has on each phone. A phone reports once a day when the app is opened,
                        and right after an update. Apps from before this was added do not appear until they are updated.
                    </p>
                </div>
                <button type="button" className="btn btn-secondary av-btn" onClick={() => setAttempt(n => n + 1)} disabled={!current}>
                    {current ? <RefreshCw size={15} /> : <Loader2 size={15} className="animate-spin" />} Refresh
                </button>
            </div>

            {versionsFailed && <p className="av-sub" role="alert">The version counts could not be loaded. Use Refresh to try again.</p>}
            {versions && versions.length > 0 && (
                <div className="av-versions">
                    {versions.map(v => {
                        const active = view.kind === 'version' && view.release === v.release;
                        const label = `${appName(v.app)} ${v.label}`;
                        return (
                            <button key={v.release} type="button" aria-pressed={active}
                                className={`av-version ${active ? 'is-active' : ''}`}
                                onClick={() => (active ? showAll() : setView({ kind: 'version', release: v.release, label }))}>
                                <span className="av-version-top">
                                    <span className="av-strong">{v.label}</span>
                                    {newest[v.app] === v.release
                                        ? <span className="av-badge av-badge--good">Newest</span>
                                        : <span className="av-badge av-badge--warn">Older</span>}
                                </span>
                                <span className="av-muted">{appName(v.app)}{v.commit && ` · ${v.commit}`}</span>
                                <span><span className="av-count">{v.phones}</span> <span className="av-muted">{v.phones === 1 ? 'phone' : 'phones'} in {ACTIVE_DAYS} days</span></span>
                            </button>
                        );
                    })}
                </div>
            )}

            <form className="glass-panel av-search" onSubmit={submit}>
                <input className="input-field" type="search" value={text} maxLength={80} aria-label="Search people"
                    placeholder="Name, email or business starts with…" onChange={e => setText(e.target.value)} />
                <button type="submit" className="btn btn-primary av-btn" disabled={text.trim().length < 2}><Search size={15} /> Search</button>
                {view.kind !== 'all' && (
                    <button type="button" className="btn btn-secondary av-btn" onClick={showAll}><ArrowLeft size={15} /> All phones</button>
                )}
            </form>

            <h2 className="av-strong">{heading}</h2>
            <div className="glass-panel av-table-wrap">
                {!current ? (
                    <div className="av-empty"><Loader2 size={22} className="animate-spin" /><div>Loading…</div></div>
                ) : current.failed && current.rows.length === 0 ? (
                    <div className="av-empty" role="alert">Could not load the phones. Use Refresh to try again.</div>
                ) : current.rows.length === 0 ? (
                    <div className="av-empty">
                        <Smartphone size={30} />
                        <div>{view.kind === 'search' ? 'Nobody found. Try the start of the name, email or business.' : 'No phones recorded yet.'}</div>
                    </div>
                ) : (
                    <table className="av-table">
                        <thead><tr><th>Person</th><th>Business</th><th>App version</th><th>Phone</th><th>Last used</th><th>Status</th></tr></thead>
                        <tbody>
                            {current.rows.map(i => (
                                <tr key={i.id}>
                                    <td>
                                        <button type="button" className="av-person" title="Show all phones of this person"
                                            onClick={() => setView({ kind: 'person', userId: i.userId, label: i.userName || i.userEmail || 'this person' })}>
                                            {i.userName || i.userEmail || 'Unnamed'}
                                        </button>
                                        <div className="av-muted">{[i.role && (BUILT_IN_ROLE_LABELS[i.role] ?? 'Custom role'), i.userEmail].filter(Boolean).join(' · ')}</div>
                                    </td>
                                    <td>{i.businessName || '—'}</td>
                                    <td>
                                        <span className="av-strong">{versionLabel(i)}</span>{' '}
                                        {newest[i.app] && i.release < newest[i.app] && <span className="av-badge av-badge--warn">Older</span>}
                                        <div className="av-muted">{appName(i.app)}{i.commit && ` · ${i.commit}`}</div>
                                    </td>
                                    <td>{i.device || '—'}<div className="av-muted">{i.os}</div></td>
                                    <td>{lastSeenText(i)}</td>
                                    <td><StateBadge install={i} /></td>
                                </tr>
                            ))}
                        </tbody>
                    </table>
                )}
                {current?.last && (
                    <div className="av-more">
                        <button type="button" className="btn btn-secondary av-btn" onClick={loadMore} disabled={loadingMore}>
                            {loadingMore && <Loader2 size={15} className="animate-spin" />} {current.failed ? 'Try again' : 'Show more'}
                        </button>
                    </div>
                )}
            </div>
        </>
    );
}
