import { useEffect, useState } from 'react';
import { collection, getDocs, limit, query, where } from 'firebase/firestore';
import { db } from '../firebase';
import {
    APP_INSTALLS_COLLECTION, appName, byLastSeen, installState, lastSeenText, versionLabel, type AppInstall, type InstallState,
} from '../utils/appInstalls';
import './AppVersionsSection.css';

const STATE: Record<InstallState, { label: string; tone: string; hint: string }> = {
    active: { label: 'In use', tone: 'av-badge--good', hint: 'Opened in the last 30 days.' },
    signedOut: { label: 'Signed out', tone: '', hint: 'This person signed out on this phone.' },
    inactive: { label: 'Inactive', tone: '', hint: 'Not opened for 30 days. The app may have been removed.' },
};

export function StateBadge({ install }: { install: AppInstall }) {
    const s = STATE[installState(install)];
    return <span className={`av-badge ${s.tone}`} title={s.hint}>{s.label}</span>;
}

/** Every phone a person uses the app on now, for a support ticket. */
export function UserPhones({ userId }: { userId: string }) {
    const [result, setResult] = useState<{ userId: string; rows: AppInstall[] | null }>();
    useEffect(() => {
        let active = true;
        getDocs(query(collection(db, APP_INSTALLS_COLLECTION), where('userId', '==', userId), limit(20)))
            .then(snap => snap.docs.map(d => ({ ...d.data(), id: d.id }) as AppInstall).sort(byLastSeen))
            .catch(() => null)
            .then(rows => { if (active) setResult({ userId, rows }); });
        return () => { active = false; };
    }, [userId]);

    if (result?.userId !== userId) return <span className="av-muted">Loading phones…</span>;
    if (!result.rows) return <span className="av-muted">Could not load this person's phones.</span>;
    if (result.rows.length === 0) return <span className="av-muted">No phone recorded. They use the website, or an app from before versions were recorded.</span>;
    return (
        <ul className="av-phones">
            {result.rows.map(i => (
                <li key={i.id}>
                    <span className="av-strong">{appName(i.app)} {versionLabel(i)}</span>{' '}
                    · {[i.device, i.os].filter(Boolean).join(' · ')} · {lastSeenText(i)} <StateBadge install={i} />
                </li>
            ))}
        </ul>
    );
}
