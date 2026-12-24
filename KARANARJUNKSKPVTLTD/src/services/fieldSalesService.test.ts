import { describe, expect, it } from 'vitest';
import {
    dateKeysBetween, haversineKm, istDateKey, mapsRouteUrl, monthEnd, monthKeysBetween, pathDistanceKm,
    sessionDistanceKm, sessionPath, sessionStops, unendedSessions, type DaySession, type RoutePoint, type SalesVisit,
} from './fieldSalesService';
import { buildPlanEntitlement, derivePlanEditorState, isFeatureGroupAllowed, navFeatureGroupForPath } from '../utils/subscriptionCatalog';
import type { PlanEntitlements } from '../utils/subscriptionPlans';

const ent = (features: string[] | null): PlanEntitlements => ({
    planId: 'p', status: 'active', hasSubscription: true, screens: new Set(['worklist']),
    features: features ? new Set(features) : null, modules: null, defaultLandingPath: null,
} as PlanEntitlements);

describe('Field Sales is a paid add-on', () => {
    it('is off unless the plan carries its on-marker', () => {
        expect(isFeatureGroupAllowed('fieldSales', ent(null))).toBe(false);
        expect(isFeatureGroupAllowed('fieldSales', ent(['worklist.partners']))).toBe(false);
        expect(isFeatureGroupAllowed('fieldSales', ent(['fieldSales.__on__']))).toBe(true);
    });
    it('gates both of its routes', () => {
        expect(navFeatureGroupForPath('/field-sales')).toBe('fieldSales');
        expect(navFeatureGroupForPath('/sales-team')).toBe('fieldSales');
        expect(navFeatureGroupForPath('/sales-targets')).toBeNull();
    });
    it('round-trips through the Super Admin plan editor', () => {
        const built = buildPlanEntitlement({ enabledKeys: new Set(['worklist', 'fieldSales']), includedSections: new Set() });
        expect(built.features).toContain('fieldSales.__on__');
        expect(derivePlanEditorState(built.screens, built.features).enabledKeys.has('fieldSales')).toBe(true);
        const off = buildPlanEntitlement({ enabledKeys: new Set(['worklist']), includedSections: new Set() });
        expect(off.features).not.toContain('fieldSales.__on__');
    });
    it('leaves Team Performance behaviour unchanged', () => {
        expect(isFeatureGroupAllowed('teamPerformance', ent(null))).toBe(false);
        expect(isFeatureGroupAllowed('teamPerformance', ent(['teamPerformance.__on__']))).toBe(true);
        expect(isFeatureGroupAllowed('worklist', ent(null))).toBe(true);
    });
});

describe('IST dates', () => {
    it('uses the IST calendar day', () => {
        // 20:00 UTC on 21 Dec is 01:30 IST on 22 Dec.
        expect(istDateKey(new Date('2026-12-21T20:00:00Z'))).toBe('2026-12-22');
        expect(istDateKey(new Date('2026-12-21T18:00:00Z'))).toBe('2026-12-21');
    });
    it('lists days and months in a range', () => {
        expect(dateKeysBetween('2026-12-30', '2027-01-02')).toEqual(['2026-12-30', '2026-12-31', '2027-01-01', '2027-01-02']);
        expect(monthKeysBetween('2026-11-20', '2027-01-05')).toEqual(['2026-11', '2026-12', '2027-01']);
        expect(monthKeysBetween('2026-12-01', '2026-12-22')).toEqual(['2026-12']);
    });
});

describe('route distance', () => {
    const nashik = { lat: 19.9975, lng: 73.7898 };
    const pune = { lat: 18.5204, lng: 73.8567 };
    it('measures straight-line km', () => {
        expect(Math.round(haversineKm(nashik, pune))).toBe(164);
    });
    it('ignores GPS jitter under 30 m', () => {
        const jitter = { lat: nashik.lat + 0.0001, lng: nashik.lng };
        expect(pathDistanceKm([nashik, jitter, nashik])).toBe(0);
    });
    it('builds a Maps link only when there are points', () => {
        expect(mapsRouteUrl([])).toBeNull();
        expect(mapsRouteUrl([nashik, pune])).toContain('google.com/maps/dir/');
    });
    it('sends Maps no more than the 9 waypoints it accepts', () => {
        for (const n of [11, 12, 21, 60]) {
            const url = mapsRouteUrl(Array.from({ length: n }, (_, i) => ({ lat: 19 + i / 100, lng: 73 })))!;
            expect(new URL(url).searchParams.get('waypoints')!.split('|').length).toBeLessThanOrEqual(9);
        }
    });
    it('counts each leg once even when the phone clock is an hour slow', () => {
        const at = (ms: number) => ({ toMillis: () => ms }) as never;
        const HOUR = 3_600_000, T = 1_800_000_000_000;
        const a = { lat: 19.9, lng: 73.7 }, b = { lat: 19.8, lng: 73.7 }, c = { lat: 19.7, lng: 73.7 };
        const session = {
            id: 's', startLocation: { ...nashik, accuracy: 5 }, startedAt: at(T), endLocation: null,
            trackPoints: [a, b, c].map((p, i) => ({ ...p, at: T + i * HOUR / 2 - HOUR })),
        } as unknown as DaySession;
        const visits = [a, b, c].map((p, i) => ({
            sessionId: 's', location: { ...p, accuracy: 5 }, visitedAt: at(T + i * HOUR / 2),
        })) as unknown as SalesVisit[];
        const path = sessionPath(session, visits);
        expect(path.map(p => p.lat)).toEqual([nashik.lat, a.lat, b.lat, c.lat]);
        expect(pathDistanceKm(path)).toBe(pathDistanceKm([nashik, a, b, c]));
    });
    it('finds earlier days that were never ended, but not today', () => {
        const day = (id: string, dateKey: string, status: string) => ({ id, dateKey, status }) as DaySession;
        expect(unendedSessions([day('t', '2026-12-22', 'open'), day('y', '2026-12-21', 'open'), day('c', '2026-12-20', 'closed')], '2026-12-22')
            .map(s => s.id)).toEqual(['y']);
    });
    describe('GPS drift', () => {
        // 0.001 degrees of latitude is about 111 m.
        const north = (m: number, extra: Partial<RoutePoint> = {}): RoutePoint =>
            ({ lat: nashik.lat + m / 111_195, lng: nashik.lng, accuracy: 15, ...extra });
        it('gives 0 km when a day starts and ends at one place 120 m of drift apart', () => {
            expect(pathDistanceKm([north(0), north(120)])).toBe(0);
        });
        it('gives 0 km for hours of drift around one shop', () => {
            const drift = [0, 90, -40, 120, 10, 140, -5, 110].map((m, i) => north(m, { tracked: i > 0, at: 1 + i * 600_000 }));
            expect(pathDistanceKm(drift)).toBe(0);
        });
        it('keeps both legs of a real round trip', () => {
            expect(pathDistanceKm([north(0), north(5000), north(80)])).toBeCloseTo(9.9, 1);
        });
        it('adds up a slow walk made of short steps', () => {
            const walk = Array.from({ length: 21 }, (_, i) => north(i * 100, { tracked: true, at: 1 + i * 90_000 }));
            expect(pathDistanceKm(walk)).toBe(2);
        });
        it('ignores loose fixes and impossible jumps', () => {
            const T = 1_800_000_000_000;
            expect(pathDistanceKm([north(0), north(3000, { tracked: true, accuracy: 900 }), north(0)])).toBe(0);
            expect(pathDistanceKm([north(0, { at: T }), north(50_000, { tracked: true, at: T + 60_000 }), north(20, { at: T + 120_000 })])).toBe(0);
        });
    });

    it('measures each session of a day from its own visits, in visit order', () => {
        const v = (id: string, sessionId: string, lat: number, visitedAtMs: number) =>
            ({ id, sessionId, location: { lat, lng: 73.7, accuracy: 5 }, visitedAt: null, visitedAtMs }) as unknown as SalesVisit;
        const visits = [v('late', 's1', 19.8, 300), v('other', 's2', 15, 250), v('early', 's1', 19.9, 200)];
        const s1 = { id: 's1', startLocation: { lat: 20, lng: 73.7, accuracy: 5 }, startedAtMs: 100, startedAt: null, distanceKm: 0.1 } as unknown as DaySession;
        expect(sessionStops(s1, visits).map(x => x.id)).toEqual(['early', 'late']);
        expect(sessionDistanceKm(s1, visits)).toBeCloseTo(22.2, 1);
        // No points to measure: keep what was stored.
        expect(sessionDistanceKm({ id: 'x', startLocation: null, distanceKm: 7 } as unknown as DaySession, [])).toBe(7);
    });

    it('knows how long a month is', () => {
        expect(monthEnd('2026-12')).toBe('2026-12-31');
        expect(monthEnd('2028-02')).toBe('2028-02-29');
    });
});
