import { useEffect, useRef } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';

export interface MapPin { lat: number; lng: number; label: string; title: string; kind: 'start' | 'stop' | 'end' }

/** A day's route: a line through the points in order, with a pin per place. */
export default function RouteMap({ line, pins }: { line: { lat: number; lng: number }[]; pins: MapPin[] }) {
    const box = useRef<HTMLDivElement>(null);
    const layer = useRef<{ map: L.Map; group: L.FeatureGroup } | null>(null);
    // The rows are rebuilt on every snapshot; redraw only when a point changed.
    const drawn = JSON.stringify([line.map(p => [p.lat, p.lng]), pins]);

    useEffect(() => {
        if (!box.current) return;
        const map = L.map(box.current, { scrollWheelZoom: false });
        L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
            maxZoom: 19, attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors',
        }).addTo(map);
        layer.current = { map, group: L.featureGroup().addTo(map) };
        return () => { layer.current = null; map.remove(); };
    }, []);

    useEffect(() => {
        if (!layer.current) return;
        const { map, group } = layer.current;
        group.clearLayers();
        if (line.length > 1) L.polyline(line, { className: 'fs-map-line' }).addTo(group);
        for (const p of pins) {
            const label = document.createElement('span');
            label.textContent = p.label;
            const title = document.createElement('span');
            title.textContent = p.title;
            L.marker(p, { icon: L.divIcon({ html: label, className: `fs-pin fs-pin--${p.kind}`, iconSize: [26, 26] }), alt: p.title })
                .bindPopup(title).addTo(group);
        }
        const bounds = group.getBounds();
        if (bounds.isValid()) map.fitBounds(bounds, { padding: [28, 28], maxZoom: 16 });
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [drawn]);

    return <div ref={box} className="fs-map" />;
}
