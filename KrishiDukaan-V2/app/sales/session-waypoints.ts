import { haversineDistance, type LatLng } from '../utils/haversine';

/** Breadcrumbs looser than this are ignored (same limit as the sales app). */
const MAX_ACCURACY_M = 200;
/** Shorter moves cannot be told apart from GPS drift. */
const MIN_MOVE_KM = 0.15;

type Geo = { latitude: number; longitude: number };

type SessionLike = {
  id: string;
  startGeo: Geo;
  startedAt: unknown;
  trackPoints?: { lat: number; lng: number; at: number; accuracyM?: number }[];
};

type VisitLike = { daySessionId?: string | null; geo: Geo | null; visitedAt: unknown };

const millis = (t: unknown): number =>
  typeof (t as { toMillis?: unknown } | null)?.toMillis === 'function' ? (t as { toMillis: () => number }).toMillis() : 0;

/**
 * Points of one session in travel order: start, its visits and breadcrumbs by
 * time, end. Only this session's visits count: a second session on the same day
 * used to include the first one's stops again. A point within 150 m of the last
 * counted one is GPS drift, so a day that starts and ends at one place has a
 * single point, i.e. 0 km. Keep in step with DaySessionRepository.waypointsFor
 * in the sales app.
 */
export function sessionWaypoints(session: SessionLike, visits: VisitLike[], end: LatLng): LatLng[] {
  const startedMs = millis(session.startedAt);
  const items: { at: number; p: LatLng }[] = (session.trackPoints ?? [])
    .filter((t) => (t.accuracyM ?? 0) <= MAX_ACCURACY_M)
    .map((t) => ({ at: t.at, p: { lat: t.lat, lng: t.lng } }));
  // A visit still waiting for its server time follows the one before it.
  let prev = startedMs;
  for (const v of visits) {
    const own = v.daySessionId ? v.daySessionId === session.id : (millis(v.visitedAt) || prev) >= startedMs;
    if (!own || !v.geo) continue;
    prev = millis(v.visitedAt) || prev;
    items.push({ at: prev, p: { lat: v.geo.latitude, lng: v.geo.longitude } });
  }
  items.sort((a, b) => a.at - b.at);

  const out: LatLng[] = [{ lat: session.startGeo.latitude, lng: session.startGeo.longitude }];
  for (const p of [...items.map((i) => i.p), end]) {
    if (haversineDistance(out[out.length - 1], p) >= MIN_MOVE_KM) out.push(p);
  }
  return out;
}
