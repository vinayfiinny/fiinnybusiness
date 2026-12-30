import { describe, expect, it } from 'vitest';
import { browserClient, byLastSeen, clientLabel, daysSince, installState, newestByApp, type AppInstall } from './appInstalls';

const now = Date.parse('2026-12-30T12:00:00Z');
const ts = (iso: string) => ({ toDate: () => new Date(iso) });
const phone = (over: Partial<AppInstall>): AppInstall => ({
    id: 'x', userId: 'u', app: 'erp-karanarjun', version: '2.1.4', build: 142, release: 'r', lastSeenAt: ts('2026-12-30T05:00:00Z'), ...over,
});

describe('installed versions', () => {
    it('tells active, signed-out and long-unseen phones apart', () => {
        expect(installState(phone({}), now)).toBe('active');
        expect(installState(phone({ signedOutAt: ts('2026-12-30T05:00:00Z') }), now)).toBe('signedOut');
        expect(installState(phone({ lastSeenAt: ts('2026-11-01T05:00:00Z'), signedOutAt: ts('2026-11-01T05:00:00Z') }), now)).toBe('inactive');
        expect(installState(phone({ lastSeenAt: null }), now)).toBe('inactive');
    });
    it('counts India-time days', () => {
        expect(daysSince(ts('2026-12-30T05:00:00Z'), now)).toBe(0);
        // 29 Dec 23:50 and 30 Dec 00:10 in India.
        expect(daysSince(ts('2026-12-29T18:20:00Z'), now)).toBe(1);
        expect(daysSince(ts('2026-12-29T18:40:00Z'), now)).toBe(0);
        expect(daysSince(ts('2026-12-31T12:00:00Z'), now)).toBe(0);
        expect([daysSince(undefined, now), daysSince(null, now), daysSince('soon', now)]).toEqual([null, null, null]);
    });
    it('finds the newest build per app and the latest phone', () => {
        expect(newestByApp([
            { app: 'a', release: 'a|0002.0009.0000|0000000009' }, { app: 'a', release: 'a|0002.0010.0000|0000000001' },
            { app: 'b', release: 'b|0001.0000.0000|0000000001' },
        ])).toEqual({ a: 'a|0002.0010.0000|0000000001', b: 'b|0001.0000.0000|0000000001' });
        const old = phone({ id: 'old', lastSeenAt: ts('2026-12-01T00:00:00Z') });
        expect([old, phone({ id: 'new' })].sort(byLastSeen).map(p => p.id)).toEqual(['new', 'old']);
    });
    it('describes what a ticket was raised on', () => {
        expect(clientLabel({ app: 'erp-karanarjun', version: '2.1.4', build: 142, device: 'Samsung SM-A125F', os: 'Android 13' }))
            .toBe('KaranArjun ERP app 2.1.4 (142) · Samsung SM-A125F · Android 13');
        expect(clientLabel(undefined)).toBe('');
        expect(clientLabel({})).toBe('');
    });
    it.each([
        ['Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36', 'Website · Chrome 131 · Windows'],
        ['Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0', 'Website · Edge 131 · Windows'],
        ['Mozilla/5.0 (Linux; Android 13; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36', 'Website · Chrome 130 · Android 13'],
        ['Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1', 'Website · Safari 17 · iOS'],
        ['', 'Website · Other browser · Other system'],
    ])('names the browser', (ua, want) => expect(clientLabel(browserClient(ua))).toBe(want));
});
