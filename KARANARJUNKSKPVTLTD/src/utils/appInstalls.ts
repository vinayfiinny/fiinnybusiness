// Installed app versions: appInstalls/{uid}_{installId}, one record per person
// per phone, written by the mobile app at most once a day
// (krishidukan_erp_app/lib/core/install_info.dart).

export const APP_INSTALLS_COLLECTION = 'appInstalls';

/** A phone not seen for this long counts as inactive (perhaps uninstalled). */
export const ACTIVE_DAYS = 30;
const DAY_MS = 86_400_000;

export interface AppInstall {
    id: string;
    userId: string;
    userName?: string;
    userEmail?: string;
    role?: string;
    tenantId?: string;
    businessName?: string;
    app: string;
    version: string;
    build: number;
    /** Sorts builds of one app from old to new as text. */
    release: string;
    commit?: string;
    device?: string;
    os?: string;
    firstSeenAt?: unknown;
    lastSeenAt?: unknown;
    signedOutAt?: unknown;
}

/** What a support ticket was raised on, kept as it was then. */
export interface TicketClient {
    app?: string;
    version?: string;
    build?: number;
    commit?: string;
    device?: string;
    os?: string;
}

const APP_NAMES: Record<string, string> = {
    'erp-karanarjun': 'KaranArjun ERP app',
    'erp-ios': 'KrishiDukan ERP iPhone app',
    'erp-agrimass': 'Agrimass app',
    web: 'Website',
};
export const appName = (id: string | undefined): string => APP_NAMES[id ?? ''] ?? (id || 'Unknown app');

export const versionLabel = (v: { version?: string; build?: number }): string =>
    v.version ? `${v.version}${v.build ? ` (${v.build})` : ''}` : '';

/** "KaranArjun ERP app 2.1.4 (142) · Samsung SM-A125F · Android 13" */
export function clientLabel(c: TicketClient | undefined): string {
    if (!c?.app) return '';
    return [`${appName(c.app)} ${versionLabel(c)}`.trim(), c.device, c.os].filter(Boolean).join(' · ');
}

export function toMillis(ts: unknown): number {
    if (ts && typeof ts === 'object' && 'toDate' in ts && typeof ts.toDate === 'function') {
        const ms = (ts.toDate() as Date).getTime();
        return Number.isNaN(ms) ? 0 : ms;
    }
    return 0;
}

export type InstallState = 'active' | 'signedOut' | 'inactive';

export function installState(i: AppInstall, now = Date.now()): InstallState {
    if (now - toMillis(i.lastSeenAt) > ACTIVE_DAYS * DAY_MS) return 'inactive';
    return i.signedOutAt ? 'signedOut' : 'active';
}

/** Whole India-time days since the phone was last seen (0 = today), or null. */
export function daysSince(ts: unknown, now = Date.now()): number | null {
    const ms = toMillis(ts);
    if (!ms) return null;
    const day = (t: number) => Math.floor((t + 5.5 * 3_600_000) / DAY_MS);
    return Math.max(0, day(now) - day(ms));
}

export function lastSeenText(install: AppInstall): string {
    const days = daysSince(install.lastSeenAt);
    if (days === null) return '—';
    return days === 0 ? 'Today' : days === 1 ? 'Yesterday' : `${days} days ago`;
}

export const byLastSeen = (a: AppInstall, b: AppInstall): number => toMillis(b.lastSeenAt) - toMillis(a.lastSeenAt);

/** Newest release of each app, from releases sorted newest first per app. */
export function newestByApp(releases: { app: string; release: string }[]): Record<string, string> {
    const out: Record<string, string> = {};
    for (const r of releases) if (!out[r.app] || r.release > out[r.app]) out[r.app] = r.release;
    return out;
}

/** The browser a web ticket is raised from, in words. */
export function browserClient(ua: string): TicketClient {
    const pick = (re: RegExp, name: string) => { const m = ua.match(re); return m ? `${name} ${m[1]}` : ''; };
    const device = pick(/Edg(?:A|iOS)?\/(\d+)/, 'Edge') || pick(/OPR\/(\d+)/, 'Opera') || pick(/SamsungBrowser\/(\d+)/, 'Samsung Internet')
        || pick(/(?:Firefox|FxiOS)\/(\d+)/, 'Firefox') || pick(/(?:Chrome|CriOS)\/(\d+)/, 'Chrome')
        || pick(/Version\/(\d+)[\d.]* (?:Mobile\/\S+ )?Safari/, 'Safari') || 'Other browser';
    const os = pick(/Android (\d+)/, 'Android') || (/iPhone|iPad/.test(ua) ? 'iOS' : '') || (/Windows/.test(ua) ? 'Windows' : '')
        || (/Mac OS X/.test(ua) ? 'macOS' : '') || (/Linux/.test(ua) ? 'Linux' : '') || 'Other system';
    return { app: 'web', device, os };
}
