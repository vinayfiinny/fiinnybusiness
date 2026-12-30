"use client";

import { useCallback, useEffect, useMemo, useState, type FormEvent } from "react";
import {
  collection, getCountFromServer, getDocs, limit, orderBy, query, startAfter, where,
  type QueryConstraint, type QueryDocumentSnapshot,
} from "firebase/firestore";
import { ArrowLeft, Loader2, RefreshCw, Search } from "lucide-react";
import { db } from "../../../firebase";
import { LoadMore } from "../../_components/load-more";
import {
  ACTIVE_DAYS, APP_INSTALLS, appName, byLastSeen, installState, lastSeenText, newestByApp, phonePrefix, versionLabel,
  type AppInstall,
} from "../../../lib/app-installs";

const PAGE_SIZE = 25;
const MAX_VERSIONS = 12;

type VersionCount = { app: string; release: string; label: string; commit: string; phones: number };
type View =
  | { kind: "all" }
  | { kind: "version"; release: string; label: string }
  | { kind: "person"; userId: string; label: string }
  | { kind: "search"; text: string };
type Page = { view: View; attempt: number; rows: AppInstall[]; last: QueryDocumentSnapshot | null; failed: boolean };

const installs = () => collection(db, APP_INSTALLS);
const toRow = (d: QueryDocumentSnapshot) => ({ ...d.data(), id: d.id }) as AppInstall;

/** Steps from each version to the next older one, reading one record per version. */
async function loadVersions(): Promise<VersionCount[]> {
  const since = new Date(Date.now() - ACTIVE_DAYS * 86_400_000);
  const found: Promise<VersionCount>[] = [];
  let last: string | null = null;
  while (found.length < MAX_VERSIONS) {
    const older: QueryConstraint[] = last ? [where("release", "<", last)] : [];
    const snap = await getDocs(query(installs(), ...older, orderBy("release", "desc"), limit(1)));
    if (snap.empty) break;
    const row = toRow(snap.docs[0]);
    last = row.release;
    found.push(
      getCountFromServer(
        query(installs(), where("release", "==", row.release), where("lastSeenAt", ">=", since), orderBy("lastSeenAt", "desc")),
      ).then((c) => ({ app: row.app, release: row.release, label: versionLabel(row), commit: row.commit ?? "", phones: c.data().count })),
    );
  }
  return Promise.all(found);
}

async function searchInstalls(text: string): Promise<AppInstall[]> {
  const q = text.trim().toLowerCase();
  const phone = phonePrefix(text);
  const asked: [string, string][] = phone ? [["userPhone", phone]] : q.includes("@") ? [["userEmail", q]] : [["searchName", q], ["userEmail", q]];
  const snaps = await Promise.all(
    asked.map(([f, v]) => getDocs(query(installs(), where(f, ">=", v), where(f, "<", `${v}\uf8ff`), limit(PAGE_SIZE)))),
  );
  const rows = new Map(snaps.flatMap((s) => s.docs).map((d) => [d.id, toRow(d)] as const));
  return Array.from(rows.values()).sort(byLastSeen);
}

async function fetchPage(v: View, after: QueryDocumentSnapshot | null): Promise<Pick<Page, "rows" | "last">> {
  if (v.kind === "search") return { rows: await searchInstalls(v.text), last: null };
  if (v.kind === "person") {
    const snap = await getDocs(query(installs(), where("userId", "==", v.userId), limit(50)));
    return { rows: snap.docs.map(toRow).sort(byLastSeen), last: null };
  }
  const snap = await getDocs(
    query(
      installs(), ...(v.kind === "version" ? [where("release", "==", v.release)] : []),
      orderBy("lastSeenAt", "desc"), ...(after ? [startAfter(after)] : []), limit(PAGE_SIZE + 1),
    ),
  );
  const docs = snap.docs.slice(0, PAGE_SIZE);
  return { rows: docs.map(toRow), last: snap.size > PAGE_SIZE ? docs[docs.length - 1] : null };
}

const badge = "inline-block whitespace-nowrap rounded-full px-2 py-0.5 text-[11px] font-bold";
const stateTone = { "In use": "bg-primary/10 text-primary", "Signed out": "bg-surface-container text-on-surface-variant", Inactive: "bg-surface-container text-on-surface-variant" };
const button = "inline-flex items-center gap-1.5 rounded-xl border border-outline-variant/40 bg-white px-3 py-2 text-sm font-semibold disabled:opacity-50";

/** Which build of the app each person has on each phone. Reads only what is shown. */
export function InstalledVersions() {
  const [versions, setVersions] = useState<VersionCount[] | null>(null);
  const [versionsFailed, setVersionsFailed] = useState(false);
  const [view, setView] = useState<View>({ kind: "all" });
  const [text, setText] = useState("");
  const [attempt, setAttempt] = useState(0);
  const [page, setPage] = useState<Page>();
  const [loadingMore, setLoadingMore] = useState(false);

  useEffect(() => {
    let active = true;
    loadVersions()
      .then((v) => { if (active) { setVersions(v); setVersionsFailed(false); } })
      .catch((e) => { console.error("[appInstalls] counts failed", e); if (active) setVersionsFailed(true); });
    return () => { active = false; };
  }, [attempt]);

  useEffect(() => {
    let active = true;
    fetchPage(view, null)
      .then((p) => { if (active) setPage({ view, attempt, ...p, failed: false }); })
      .catch((e) => { console.error("[appInstalls] list failed", e); if (active) setPage({ view, attempt, rows: [], last: null, failed: true }); });
    return () => { active = false; };
  }, [view, attempt]);

  const current = page?.view === view && page.attempt === attempt ? page : undefined;
  const newest = useMemo(() => newestByApp(versions ?? []), [versions]);

  const loadMore = useCallback(async () => {
    if (!current?.last || loadingMore) return;
    setLoadingMore(true);
    try {
      const next = await fetchPage(view, current.last);
      setPage((p) => (p === current ? { ...current, rows: [...current.rows, ...next.rows], last: next.last, failed: false } : p));
    } catch (e) {
      console.error("[appInstalls] next page failed", e);
      setPage((p) => (p === current ? { ...current, failed: true } : p));
    } finally {
      setLoadingMore(false);
    }
  }, [current, loadingMore, view]);

  const showAll = () => { setText(""); setView({ kind: "all" }); };
  const submit = (e: FormEvent) => {
    e.preventDefault();
    if (text.trim().length >= 2) setView({ kind: "search", text: text.trim() });
  };
  const heading =
    view.kind === "all" ? "All phones, last used first"
    : view.kind === "version" ? `Phones on ${view.label}`
    : view.kind === "person" ? `All phones of ${view.label}`
    : `Results for “${view.text}”`;

  return (
    <section className="space-y-4">
      <div className="flex flex-wrap items-start justify-between gap-4">
        <div className="max-w-2xl">
          <h2 className="text-xl font-black text-on-surface">Installed versions</h2>
          <p className="mt-1 text-sm text-on-surface-variant">
            Which build each person has on each phone. A phone reports once a day when the app is opened, and right after an
            update. For now this covers the Sales app; the KrishiDukan app joins with its next release.
          </p>
        </div>
        <button type="button" className={button} disabled={!current} onClick={() => setAttempt((n) => n + 1)}>
          <RefreshCw className={`h-4 w-4 ${current ? "" : "animate-spin"}`} /> Refresh
        </button>
      </div>

      {versionsFailed && (
        <p role="alert" className="text-sm font-semibold text-red-600">The version counts could not be loaded. Use Refresh to try again.</p>
      )}
      {versions && versions.length > 0 && (
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          {versions.map((v) => {
            const active = view.kind === "version" && view.release === v.release;
            return (
              <button
                key={v.release}
                type="button"
                aria-pressed={active}
                onClick={() => (active ? showAll() : setView({ kind: "version", release: v.release, label: `${appName(v.app)} ${v.label}` }))}
                className={`rounded-2xl border p-4 text-left transition-colors ${active ? "border-primary bg-primary/5" : "border-outline-variant/30 bg-white hover:border-primary/50"}`}
              >
                <span className="flex items-center justify-between gap-2">
                  <span className="font-bold text-on-surface">{v.label}</span>
                  {newest[v.app] === v.release
                    ? <span className={`${badge} bg-primary/10 text-primary`}>Newest</span>
                    : <span className={`${badge} bg-amber-100 text-amber-800`}>Older</span>}
                </span>
                <span className="block text-xs text-on-surface-variant">{appName(v.app)}{v.commit && ` · ${v.commit}`}</span>
                <span className="mt-1 block text-xs text-on-surface-variant">
                  <b className="text-lg text-on-surface">{v.phones}</b> {v.phones === 1 ? "phone" : "phones"} in {ACTIVE_DAYS} days
                </span>
              </button>
            );
          })}
        </div>
      )}

      <form onSubmit={submit} className="flex flex-wrap items-center gap-2">
        <input
          type="search"
          value={text}
          maxLength={80}
          aria-label="Search people"
          placeholder="Name, email or phone starts with…"
          onChange={(e) => setText(e.target.value)}
          className="min-w-0 flex-1 basis-60 rounded-xl border border-outline-variant/40 bg-white px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 sm:max-w-sm"
        />
        <button type="submit" className={button} disabled={text.trim().length < 2}><Search className="h-4 w-4" /> Search</button>
        {view.kind !== "all" && (
          <button type="button" className={button} onClick={showAll}><ArrowLeft className="h-4 w-4" /> All phones</button>
        )}
      </form>

      <h3 className="text-sm font-bold text-on-surface">{heading}</h3>
      <div className="overflow-x-auto rounded-2xl border border-outline-variant/30 bg-white">
        {!current ? (
          <p className="flex items-center justify-center gap-2 p-10 text-sm text-on-surface-variant"><Loader2 className="h-4 w-4 animate-spin" /> Loading…</p>
        ) : current.failed && current.rows.length === 0 ? (
          <p role="alert" className="p-10 text-center text-sm text-red-600">Could not load the phones. Use Refresh to try again.</p>
        ) : current.rows.length === 0 ? (
          <p className="p-10 text-center text-sm text-on-surface-variant">
            {view.kind === "search" ? "Nobody found. Try the start of the name, email or phone number." : "No phones recorded yet."}
          </p>
        ) : (
          <table className="w-full min-w-[720px] text-left text-sm">
            <thead className="text-[11px] uppercase tracking-wide text-on-surface-variant">
              <tr>{["Person", "App version", "Phone", "Last used", "Status"].map((h) => <th key={h} className="px-4 py-3 font-bold">{h}</th>)}</tr>
            </thead>
            <tbody>
              {current.rows.map((i) => {
                const state = installState(i);
                return (
                  <tr key={i.id} className="border-t border-outline-variant/20 align-top">
                    <td className="px-4 py-3">
                      <button
                        type="button"
                        title="Show all phones of this person"
                        className="text-left font-bold text-on-surface hover:text-primary hover:underline"
                        onClick={() => setView({ kind: "person", userId: i.userId, label: i.userName || i.userEmail || "this person" })}
                      >
                        {i.userName || i.userEmail || "Unnamed"}
                      </button>
                      <span className="block text-xs text-on-surface-variant">{[i.userPhone, i.userEmail].filter(Boolean).join(" · ")}</span>
                    </td>
                    <td className="px-4 py-3">
                      <span className="font-bold">{versionLabel(i)}</span>{" "}
                      {newest[i.app] && i.release < newest[i.app] && <span className={`${badge} bg-amber-100 text-amber-800`}>Older</span>}
                      <span className="block text-xs text-on-surface-variant">{appName(i.app)}{i.commit && ` · ${i.commit}`}</span>
                    </td>
                    <td className="px-4 py-3">{i.device || "—"}<span className="block text-xs text-on-surface-variant">{i.os}</span></td>
                    <td className="whitespace-nowrap px-4 py-3">{lastSeenText(i)}</td>
                    <td className="px-4 py-3"><span className={`${badge} ${stateTone[state]}`}>{state}</span></td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
        {current && <LoadMore hasMore={current.last !== null} loading={loadingMore} onClick={() => void loadMore()} label={current.failed ? "Try again" : "Load more"} />}
      </div>
    </section>
  );
}
