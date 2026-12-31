/**
 * Installed app versions: `appInstalls/{uid}_{installId}`, one record per person
 * per phone, written by the app at most once a day
 * (install_info.dart in sales_app and mobile). The ERP keeps the same
 * records in its own project.
 */
export const APP_INSTALLS = "appInstalls";

/** A phone not seen for this long counts as inactive (perhaps uninstalled). */
export const ACTIVE_DAYS = 30;
const DAY_MS = 86_400_000;

export type AppInstall = {
  id: string;
  userId: string;
  userName?: string;
  userEmail?: string;
  userPhone?: string;
  role?: string;
  app: string;
  version: string;
  build: number;
  /** Sorts builds of one app from old to new as text. */
  release: string;
  commit?: string;
  device?: string;
  os?: string;
  lastSeenAt?: unknown;
  signedOutAt?: unknown;
};

/** The two stores number their versions separately, so each is its own app. */
const APP_NAMES: Record<string, string> = {
  "kd-sales": "Sales app",
  "kd-android": "KrishiDukan Android",
  "kd-ios": "KrishiDukan iPhone",
};
export const appName = (id: string) => APP_NAMES[id] ?? id;

export const versionLabel = (v: { version: string; build: number }) => `${v.version} (${v.build})`;

export function toMillis(ts: unknown): number {
  if (ts && typeof ts === "object" && "toDate" in ts && typeof ts.toDate === "function") {
    const ms = (ts.toDate() as Date).getTime();
    return Number.isNaN(ms) ? 0 : ms;
  }
  return 0;
}

export const byLastSeen = (a: AppInstall, b: AppInstall) => toMillis(b.lastSeenAt) - toMillis(a.lastSeenAt);

export function installState(i: AppInstall, now = Date.now()): "In use" | "Signed out" | "Inactive" {
  if (now - toMillis(i.lastSeenAt) > ACTIVE_DAYS * DAY_MS) return "Inactive";
  return i.signedOutAt ? "Signed out" : "In use";
}

/** "Today", "Yesterday" or "5 days ago", by India-time day. */
export function lastSeenText(i: AppInstall, now = Date.now()): string {
  const ms = toMillis(i.lastSeenAt);
  if (!ms) return "—";
  const day = (t: number) => Math.floor((t + 5.5 * 3_600_000) / DAY_MS);
  const days = Math.max(0, day(now) - day(ms));
  return days === 0 ? "Today" : days === 1 ? "Yesterday" : `${days} days ago`;
}

/** Newest release of each app. */
export function newestByApp(releases: { app: string; release: string }[]): Record<string, string> {
  const out: Record<string, string> = {};
  for (const r of releases) if (!out[r.app] || r.release > out[r.app]) out[r.app] = r.release;
  return out;
}

/** The start of a phone number as stored (+91…), however it is typed. */
export function phonePrefix(text: string): string | null {
  if (!/^[+\d][\d\s-]*$/.test(text.trim())) return null;
  const digits = text.replace(/\D/g, "");
  if (digits.length < 3) return null;
  if (text.trim().startsWith("+")) return `+${digits}`;
  return digits.length > 10 && digits.startsWith("91") ? `+${digits}` : `+91${digits.replace(/^0/, "")}`;
}
