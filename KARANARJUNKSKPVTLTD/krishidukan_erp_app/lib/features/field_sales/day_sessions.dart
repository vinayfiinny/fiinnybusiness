import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import '../../widgets/ui.dart';
import 'field_sales_models.dart';
import 'field_sales_repository.dart';
import 'field_sales_screen.dart' show VisitTile;

/// Off in tests, which have no network.
final mapTilesProvider = Provider<bool>((ref) => true);

String _times(DaySession s) =>
    '${fmtIstTime(s.startedAt)} – ${s.isOpen ? 'in progress' : fmtIstTime(s.endedAt)}';

String _stores(int n) => n == 1 ? '1 store' : '$n stores';

void _openSession(BuildContext context, FsRange range, String id) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DaySessionScreen(range: range, sessionId: id),
      ),
    );

/// Day sessions, newest first — the rep's own, or (showRep) the team's.
class DaySessionList extends StatelessWidget {
  const DaySessionList({
    super.key,
    required this.range,
    required this.sessions,
    required this.visits,
    this.showRep = false,
  });
  final FsRange range;
  final List<DaySession> sessions;
  final List<SalesVisit> visits;
  final bool showRep;

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) {
      return const EmptyNote(
        'No daily sessions in this period.',
        icon: Icons.route_outlined,
      );
    }
    int ms(DaySession s) => s.startedAt?.millisecondsSinceEpoch ?? 1 << 52;
    final rows = [...sessions]
      ..sort((a, b) {
        final byDay = b.dateKey.compareTo(a.dateKey);
        return byDay != 0 ? byDay : ms(b).compareTo(ms(a));
      });
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
      children: [
        for (final s in rows) _tile(context, s),
        Text(
          'Distance is a straight-line estimate along the recorded points. GPS drift under 150 m is ignored.',
          style: AppText.label,
        ),
      ],
    );
  }

  Widget _tile(BuildContext context, DaySession s) {
    final stops = s.stops(visits);
    final km = s.distance(visits);
    final names = stops.map((v) => v.partyName).toSet().join(', ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        onTap: () => _openSession(context, range, s.id),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    showRep
                        ? '${fmtDateKey(s.dateKey)} · ${s.repName}'
                        : fmtDateKey(s.dateKey),
                    style: AppText.body.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      _times(s),
                      _stores(storeCount(stops)),
                      if (km != null) '$km km',
                      if (s.startLocation == null) 'No GPS',
                    ].join(' · '),
                    style: AppText.label,
                  ),
                  if (names.isNotEmpty)
                    Text(
                      names,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.label,
                    ),
                ],
              ),
            ),
            if (s.isOpen) StatusChip('Live', color: AppColors.good),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }
}

/// One session, live: who, when, the route on a map, and each shop in order.
class DaySessionScreen extends ConsumerWidget {
  const DaySessionScreen({
    super.key,
    required this.range,
    required this.sessionId,
  });
  final FsRange range;
  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref
        .watch(fsSessionsProvider(range))
        .valueOrNull
        ?.where((x) => x.id == sessionId)
        .firstOrNull;
    final visits =
        ref.watch(fsVisitsProvider(range)).valueOrNull ?? const <SalesVisit>[];
    final added =
        (ref.watch(fsLeadsProvider(range.$3)).valueOrNull ??
                const <SalesLead>[])
            .where((l) => l.sessionId == sessionId);
    if (s == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Daily session')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final stops = s.stops(visits);
    final path = s.path(visits);
    final uri = mapsRouteUri(path);
    return Scaffold(
      appBar: AppBar(
        title: Text(fmtDateKey(s.dateKey)),
        actions: [
          if (uri != null)
            IconButton(
              tooltip: 'Open route in Google Maps',
              icon: const Icon(Icons.directions_rounded),
              onPressed: () =>
                  launchUrl(uri, mode: LaunchMode.externalApplication),
            ),
        ],
      ),
      body: Column(
        children: [
          if (path.isNotEmpty)
            SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.36,
              child: _RouteMap(session: s, stops: stops, path: path),
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
              children: [
                Text(s.repName, style: AppText.section),
                const SizedBox(height: 2),
                Text(
                  [
                    _times(s),
                    if (s.workedMinutes() case final m?) fmtMinutes(m),
                    _stores(storeCount(stops)),
                    '${s.distance(visits) ?? 0} km',
                  ].join(' · '),
                  style: AppText.label,
                ),
                if (path.isEmpty)
                  Text('No GPS points in this session.', style: AppText.label),
                const SizedBox(height: 12),
                if (stops.isEmpty)
                  const EmptyNote(
                    'No stores visited in this session.',
                    icon: Icons.storefront_outlined,
                  ),
                if (s.startedAt != null)
                  _mark(
                    Icons.play_circle_outline_rounded,
                    AppColors.good,
                    'Day started',
                    s.startedAt,
                  ),
                for (final (i, v) in stops.indexed) VisitTile(v, number: i + 1),
                if (s.endedAt != null)
                  _mark(
                    Icons.stop_circle_outlined,
                    AppColors.critical,
                    'Day ended',
                    s.endedAt,
                  ),
                if (added.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Stores added in this session', style: AppText.section),
                  for (final l in added)
                    Text(
                      [l.name, l.area].where((x) => x.isNotEmpty).join(', '),
                      style: AppText.body,
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _mark(IconData icon, Color color, String label, DateTime? at) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(label, style: AppText.body)),
            Text(fmtIstTime(at), style: AppText.label),
          ],
        ),
      );
}

class _RouteMap extends ConsumerWidget {
  const _RouteMap({
    required this.session,
    required this.stops,
    required this.path,
  });
  final DaySession session;
  final List<SalesVisit> stops;
  final List<PathPoint> path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final line = [for (final p in routeLine(path)) LatLng(p.lat, p.lng)];
    final start = session.startLocation, end = session.endLocation;
    return FlutterMap(
      options: MapOptions(
        initialCenter: line.first,
        initialZoom: 15,
        // One place has no extent to fit.
        initialCameraFit: line.toSet().length < 2
            ? null
            : CameraFit.coordinates(
                coordinates: line,
                padding: const EdgeInsets.all(36),
                maxZoom: 16,
              ),
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
      ),
      children: [
        if (ref.watch(mapTilesProvider))
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'com.krishidukan.erp',
          ),
        PolylineLayer(
          polylines: [
            if (line.length > 1)
              Polyline(points: line, strokeWidth: 4, color: AppColors.primary),
          ],
        ),
        MarkerLayer(
          markers: [
            if (start != null)
              _pin(
                start,
                'S',
                'Started ${fmtIstTime(session.startedAt)}',
                AppColors.good,
              ),
            if (end != null)
              _pin(
                end,
                'E',
                'Ended ${fmtIstTime(session.endedAt)}',
                AppColors.critical,
              ),
            for (final (i, v) in stops.indexed)
              if (v.location != null)
                _pin(
                  v.location!,
                  '${i + 1}',
                  '${v.partyName}, ${fmtIstTime(v.visitedAt)}',
                  AppColors.primary,
                ),
          ],
        ),
        SimpleAttributionLayer.singleLink(
          text: '© OpenStreetMap contributors',
          onTap: () => launchUrl(
            Uri.https('www.openstreetmap.org', '/copyright'),
            mode: LaunchMode.externalApplication,
          ),
        ),
      ],
    );
  }

  Marker _pin(GeoFix at, String label, String title, Color color) => Marker(
    point: LatLng(at.lat, at.lng),
    width: 28,
    height: 28,
    child: Tooltip(
      message: title,
      triggerMode: TooltipTriggerMode.tap,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2),
        ),
        child: Text(
          label,
          textScaler: TextScaler.noScaling,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );
}

/// One person's attendance on one date, editable, with that day's sessions:
/// times, distance and shops. Tapping a session opens it.
class AttendanceDay extends StatelessWidget {
  const AttendanceDay({
    super.key,
    required this.title,
    required this.status,
    required this.range,
    required this.sessions,
    required this.visits,
    required this.onChanged,
    this.card = true,
  });
  final String title;
  final String? status;
  final FsRange range;
  final List<DaySession> sessions;
  final List<SalesVisit> visits;
  final ValueChanged<String>? onChanged;
  final bool card;

  @override
  Widget build(BuildContext context) {
    final loose = visits.where((v) => v.sessionId == null).toList();
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: AppText.body.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            DropdownButton<String>(
              value: attendanceStatuses.containsKey(status) ? status : null,
              hint: const Text('Not marked'),
              underline: const SizedBox.shrink(),
              items: [
                for (final e in attendanceStatuses.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: onChanged == null
                  ? null
                  : (v) {
                      if (v != null && v != status) onChanged!(v);
                    },
            ),
          ],
        ),
        for (final s in sessions)
          InkWell(
            onTap: () => _openSession(context, range, s.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          [
                            _times(s),
                            _stores(storeCount(s.stops(visits))),
                            '${s.distance(visits) ?? 0} km',
                          ].join(' · '),
                          style: AppText.label,
                        ),
                        for (final v in s.stops(visits)) _stop(v),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 18),
                ],
              ),
            ),
          ),
        if (loose.isNotEmpty) ...[
          Text('Visits outside a session', style: AppText.label),
          for (final v in loose) _stop(v),
        ],
      ],
    );
    return card ? AppCard(child: body) : body;
  }

  Widget _stop(SalesVisit v) => Text(
    '${fmtIstTime(v.visitedAt)}  ${[v.partyName, v.partyArea].where((x) => x.isNotEmpty).join(', ')}',
    style: AppText.label.copyWith(color: AppColors.ink),
  );
}
