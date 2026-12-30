import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

import '../../core/parse.dart';
import '../analytics/models.dart';

/// Field sales data, mirroring src/services/fieldSalesService.ts field for
/// field — the web and this app read and write the same documents.

const fsSessions = 'salesDaySessions';
const fsVisits = 'salesVisits';
const fsLeads = 'salesLeads';
const fsAttendance = 'salesAttendance';
const fsExpenses = 'salesExpenses';

// ── IST dates ───────────────────────────────────────────────────────────────
const _istOffset = Duration(hours: 5, minutes: 30);

/// 'YYYY-MM-DD' of the IST calendar day containing [d] (default now).
String istDateKey([DateTime? d]) => (d ?? DateTime.now())
    .toUtc()
    .add(_istOffset)
    .toIso8601String()
    .substring(0, 10);

String istDaysAgo(int days) =>
    istDateKey(DateTime.now().subtract(Duration(days: days)));

String istMonthStart() => '${istDateKey().substring(0, 8)}01';

/// Every date key from [from] to [to] inclusive.
List<String> dateKeysBetween(String from, String to) {
  final out = <String>[];
  var cur = DateTime.parse('${from}T00:00:00Z');
  final end = DateTime.parse('${to}T00:00:00Z');
  while (!cur.isAfter(end) && out.length < 400) {
    out.add(cur.toIso8601String().substring(0, 10));
    cur = cur.add(const Duration(days: 1));
  }
  return out;
}

/// Every 'YYYY-MM' touched by [from]..[to] (at most 24 — Firestore `whereIn`
/// accepts 30).
List<String> monthKeysBetween(String from, String to) {
  final out = <String>[];
  var y = int.parse(from.substring(0, 4));
  var m = int.parse(from.substring(5, 7));
  final end = to.substring(0, 7);
  while (out.length < 24) {
    final key = '$y-${m.toString().padLeft(2, '0')}';
    out.add(key);
    if (key.compareTo(end) >= 0) break;
    m += 1;
    if (m > 12) {
      m = 1;
      y += 1;
    }
  }
  return out;
}

String fmtDateKey(String key) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec'
  ];
  final d = DateTime.parse('${key}T00:00:00Z');
  return '${d.day} ${months[d.month - 1]}';
}

/// Clock time in IST, e.g. "09:42".
String fmtIstTime(DateTime? t) {
  if (t == null) return '—';
  final ist = t.toUtc().add(_istOffset);
  return '${ist.hour.toString().padLeft(2, '0')}:${ist.minute.toString().padLeft(2, '0')}';
}

// ── Location ────────────────────────────────────────────────────────────────
class GeoFix {
  const GeoFix(this.lat, this.lng, [this.accuracy]);
  final double lat;
  final double lng;
  final int? accuracy;

  Map<String, dynamic> toMap() =>
      {'lat': lat, 'lng': lng, 'accuracy': accuracy};

  static GeoFix? fromMap(Object? v) {
    if (v is! Map) return null;
    final lat = v['lat'], lng = v['lng'];
    if (lat is! num || lng is! num) return null;
    final acc = v['accuracy'];
    return GeoFix(
        lat.toDouble(), lng.toDouble(), acc is num ? acc.round() : null);
  }
}

class PathPoint {
  const PathPoint(this.lat, this.lng, this.at,
      {this.accuracy, this.tracked = false});
  final double lat;
  final double lng;
  final int at; // epoch ms
  final int? accuracy; // metres; absent on points from before Dec 2026

  /// Recorded automatically, so it may be noise. Start, visits and end are not.
  final bool tracked;
}

double haversineKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  double rad(double x) => x * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLng = rad(lng2 - lng1);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(lat1)) *
          math.cos(rad(lat2)) *
          math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(h)));
}

/// A looser fix than this cannot say which shop the rep is at.
const maxFixAccuracyM = 200;

/// Automatic points looser than this are ignored.
const maxTrackAccuracyM = 100;

/// Nobody drives between shops faster than this: such a jump is a bad fix.
const _maxSpeedKmh = 160;

/// Shorter moves cannot be told apart from GPS drift, even with a "good" fix.
const _minMoveKm = 0.15;

/// The points that count as real movement, starting with the first usable one.
///
/// GPS drifts while a phone lies still, so movement is measured from the last
/// place the rep is known to have been, and only once they are further from it
/// than drift can explain: 150 m, or the two fixes' combined error if larger.
/// A slow walk still counts, because the starting place stays put until then.
List<PathPoint> _countedMoves(List<PathPoint> pts) {
  final kept = <PathPoint>[];
  for (final p in pts) {
    final accuracy = p.accuracy ?? 0;
    if (accuracy > (p.tracked ? maxTrackAccuracyM : maxFixAccuracyM)) continue;
    if (kept.isEmpty) {
      kept.add(p);
      continue;
    }
    final from = kept.last;
    final step = haversineKm(from.lat, from.lng, p.lat, p.lng);
    if (step < math.max(_minMoveKm, ((from.accuracy ?? 0) + accuracy) / 1000)) {
      continue;
    }
    final hours = (p.at - from.at) / 3600000;
    if (p.tracked &&
        from.at > 0 &&
        p.at > 0 &&
        hours > 0 &&
        step / hours > _maxSpeedKmh) {
      continue;
    }
    kept.add(p);
  }
  return kept;
}

/// Straight-line km along the points, without GPS drift: a day that starts and
/// ends at one place is 0 km, and a real round trip keeps both of its legs.
/// Keep in step with pathDistanceKm in src/services/fieldSalesService.ts.
double pathDistanceKm(List<PathPoint> pts) {
  final moves = _countedMoves(pts);
  var total = 0.0;
  for (var i = 1; i < moves.length; i++) {
    total += haversineKm(
        moves[i - 1].lat, moves[i - 1].lng, moves[i].lat, moves[i].lng);
  }
  return (total * 10).round() / 10;
}

/// The line to draw: start, every visit and end, plus tracked points that are
/// real movement.
List<PathPoint> routeLine(List<PathPoint> pts) {
  final moves = _countedMoves(pts).toSet();
  return [
    for (final p in pts)
      if (!p.tracked || moves.contains(p)) p
  ];
}

/// Google Maps directions to one place, from wherever the user is.
Uri mapsDirectionsUri(GeoFix f) => Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination':
          '${f.lat.toStringAsFixed(6)},${f.lng.toStringAsFixed(6)}'
    });

/// Google Maps at one place.
Uri mapsPlaceUri(GeoFix f) => Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': '${f.lat.toStringAsFixed(6)},${f.lng.toStringAsFixed(6)}'
    });

/// Google Maps directions through the day's points (Maps accepts at most 9 waypoints).
Uri? mapsRouteUri(List<PathPoint> pts) {
  if (pts.isEmpty) return null;
  String f(PathPoint p) =>
      '${p.lat.toStringAsFixed(6)},${p.lng.toStringAsFixed(6)}';
  if (pts.length == 1) {
    return Uri.https(
        'www.google.com', '/maps/search/', {'api': '1', 'query': f(pts.first)});
  }
  final middle = pts.sublist(1, pts.length - 1);
  final step = math.max(1, (middle.length / 9).ceil());
  final waypoints =
      [for (var i = 0; i < middle.length; i += step) middle[i]].take(9);
  return Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'origin': f(pts.first),
    'destination': f(pts.last),
    'travelmode': 'driving',
    if (waypoints.isNotEmpty) 'waypoints': waypoints.map(f).join('|'),
  });
}

DateTime? _ts(Object? v) => v is Timestamp ? v.toDate() : null;
String _s(Object? v) => v is String ? v : '';

/// The phone's clock when the rep tapped, or the server time on older records.
/// Offline, the server time is only the time of the later upload.
DateTime? _when(Object? ms, Object? ts) =>
    ms is num ? DateTime.fromMillisecondsSinceEpoch(ms.toInt()) : _ts(ts);
double? _n(Object? v) => v is num ? v.toDouble() : null;

// ── Records ─────────────────────────────────────────────────────────────────
class DaySession {
  DaySession.fromDoc(this.id, Map<String, dynamic> d)
      : repId = _s(d['salesExecutiveId']),
        repName = _s(d['salesExecutiveName']),
        dateKey = _s(d['dateKey']),
        isOpen = d['status'] == 'open',
        startedAt = _when(d['startedAtMs'], d['startedAt']),
        endedAt = _when(d['endedAtMs'], d['endedAt']),
        startLocation = GeoFix.fromMap(d['startLocation']),
        endLocation = GeoFix.fromMap(d['endLocation']),
        trackPoints = [
          for (final p in (d['trackPoints'] as List? ?? const []))
            if (p is Map && p['lat'] is num && p['lng'] is num)
              PathPoint(
                  (p['lat'] as num).toDouble(),
                  (p['lng'] as num).toDouble(),
                  p['at'] is num ? (p['at'] as num).toInt() : 0,
                  accuracy: p['accuracy'] is num
                      ? (p['accuracy'] as num).round()
                      : null,
                  tracked: true),
        ],
        distanceKm = _n(d['distanceKm']),
        visitCount = (d['visitCount'] as num?)?.toInt() ?? 0;

  final String id;
  final String repId;
  final String repName;
  final String dateKey;
  final bool isOpen;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final GeoFix? startLocation;
  final GeoFix? endLocation;
  final List<PathPoint> trackPoints;
  final double? distanceKm;
  final int visitCount;

  /// Minutes worked, up to [now] for an open day. Null when the day was closed
  /// later without an end time.
  int? workedMinutes([DateTime? now]) {
    final end = isOpen ? (now ?? DateTime.now()) : endedAt;
    if (startedAt == null || end == null || end.isBefore(startedAt!)) {
      return null;
    }
    return end.difference(startedAt!).inMinutes;
  }

  /// This session's visits in the order they were made.
  List<SalesVisit> stops(List<SalesVisit> visits) {
    int ms(SalesVisit v) => v.visitedAt?.millisecondsSinceEpoch ?? 1 << 52;
    return visits.where((v) => v.sessionId == id).toList()
      ..sort((a, b) => ms(a).compareTo(ms(b)));
  }

  /// Start, tracked points and visits, then end (sessionPath on web).
  ///
  /// logVisit stores a visit's fix twice: on the visit and as a route point
  /// (phone clock). Only the route point is used, because on older visits
  /// (server clock) a wrong phone clock would sort the two copies apart and
  /// count the same leg again. Start and end stay outermost.
  List<PathPoint> path(List<SalesVisit> visits,
      {GeoFix? endFix, DateTime? endAt}) {
    final visited = {
      for (final v in visits)
        if (v.location != null && v.sessionId == id)
          (v.location!.lat, v.location!.lng): v
    };
    final recorded = {for (final p in trackPoints) (p.lat, p.lng)};
    final route = <PathPoint>[
      for (final p in trackPoints)
        if (visited[(p.lat, p.lng)] case final v?)
          PathPoint(p.lat, p.lng, p.at, accuracy: v.location!.accuracy)
        else
          p,
      for (final e in visited.entries)
        if (!recorded.contains(e.key))
          PathPoint(e.key.$1, e.key.$2,
              e.value.visitedAt?.millisecondsSinceEpoch ?? 0,
              accuracy: e.value.location!.accuracy),
    ]..sort((a, b) => a.at.compareTo(b.at));
    final end = endFix ?? endLocation;
    return [
      if (startLocation != null)
        PathPoint(startLocation!.lat, startLocation!.lng,
            startedAt?.millisecondsSinceEpoch ?? 0,
            accuracy: startLocation!.accuracy),
      ...route,
      if (end != null)
        PathPoint(end.lat, end.lng,
            (endAt ?? endedAt)?.millisecondsSinceEpoch ?? 1 << 52,
            accuracy: end.accuracy),
    ];
  }

  /// Distance worked out from the points. This also gives a running figure for
  /// an open day and corrects days saved before drift was filtered. The stored
  /// value is used only when there are no points to measure.
  double? distance(List<SalesVisit> visits) {
    final p = path(visits);
    return p.length > 1 ? pathDistanceKm(p) : distanceKm;
  }
}

/// How many different shops were visited.
int storeCount(Iterable<SalesVisit> visits) =>
    visits.map((v) => v.partyId ?? v.partyName).toSet().length;

const visitPurposes = {
  'new_pitch': 'New pitch',
  'follow_up': 'Follow-up',
  'order': 'Order booking',
  'collection': 'Payment collection',
  'complaint': 'Complaint / service',
  'delivery': 'Product delivery',
  'stock_check': 'Stock check',
  'other': 'Other',
};

const leadStatuses = {
  'new': 'New',
  'interested': 'Interested',
  'negotiating': 'Negotiating',
  'won': 'Won',
  'lost': 'Lost',
  'not_interested': 'Not interested',
};

const attendanceStatuses = {
  'present': 'Present',
  'half_day': 'Half day',
  'leave': 'Leave',
  'week_off': 'Week off',
  'holiday': 'Holiday',
};

const expenseCategories = {
  'travel': 'Travel',
  'fuel': 'Fuel',
  'food': 'Food',
  'lodging': 'Lodging',
  'toll': 'Toll / parking',
  'mobile': 'Mobile / internet',
  'other': 'Other',
};

class SalesVisit {
  SalesVisit.fromDoc(this.id, Map<String, dynamic> d)
      : repId = _s(d['salesExecutiveId']),
        repName = _s(d['salesExecutiveName']),
        sessionId = d['sessionId'] is String ? d['sessionId'] as String : null,
        dateKey = _s(d['dateKey']),
        isLead = d['partyType'] == 'lead',
        partyId = d['partyId'] is String ? d['partyId'] as String : null,
        partyName = _s(d['partyName']),
        partyArea = _s(d['partyArea']),
        purpose = _s(d['purpose']),
        leadStatus =
            d['leadStatus'] is String ? d['leadStatus'] as String : null,
        orderValue = _n(d['orderValue']),
        collectedAmount = _n(d['collectedAmount']),
        notes = _s(d['notes']),
        followUpDate =
            d['followUpDate'] is String ? d['followUpDate'] as String : null,
        location = GeoFix.fromMap(d['location']),
        visitedAt = _when(d['visitedAtMs'], d['visitedAt']);

  final String id;
  final String repId;
  final String repName;
  final String? sessionId;
  final String dateKey;
  final bool isLead;
  final String? partyId;
  final String partyName;
  final String partyArea;
  final String purpose;
  final String? leadStatus;
  final double? orderValue;
  final double? collectedAmount;
  final String notes;
  final String? followUpDate;
  final GeoFix? location;
  final DateTime? visitedAt;
}

class SalesLead {
  SalesLead.fromDoc(this.id, Map<String, dynamic> d)
      : repId = _s(d['salesExecutiveId']),
        repName = _s(d['salesExecutiveName']),
        name = _s(d['name']),
        contactPerson = _s(d['contactPerson']),
        phone = _s(d['phone']),
        area = _s(d['area']),
        status = leadStatuses.containsKey(d['status'])
            ? d['status'] as String
            : 'new',
        notes = _s(d['notes']),
        location = GeoFix.fromMap(d['location']),
        sessionId = d['sessionId'] is String ? d['sessionId'] as String : null,
        lastVisitAt = _ts(d['lastVisitAt']),
        active = d['active'] != false;

  final String id;
  final String repId;
  final String repName;
  final String name;
  final String contactPerson;
  final String phone;
  final String area;
  final String status;
  final String notes;
  final GeoFix? location;

  /// The day session it was added in, when one was open.
  final String? sessionId;
  final DateTime? lastVisitAt;
  final bool active;

  bool get isOpen =>
      active && !const {'won', 'lost', 'not_interested'}.contains(status);
}

class SalesAttendance {
  SalesAttendance.fromDoc(this.id, Map<String, dynamic> d)
      : repId = _s(d['salesExecutiveId']),
        repName = _s(d['salesExecutiveName']),
        dateKey = _s(d['dateKey']),
        status = _s(d['status']),
        note = _s(d['note']);

  final String id;
  final String repId;
  final String repName;
  final String dateKey;
  final String status;
  final String note;
}

class SalesExpense {
  SalesExpense.fromDoc(this.id, Map<String, dynamic> d)
      : repId = _s(d['salesExecutiveId']),
        repName = _s(d['salesExecutiveName']),
        dateKey = _s(d['dateKey']),
        category = _s(d['category']),
        amount = _n(d['amount']) ?? 0,
        note = _s(d['note']),
        status = _s(d['status']),
        reviewNote =
            d['reviewNote'] is String ? d['reviewNote'] as String : null;

  final String id;
  final String repId;
  final String repName;
  final String dateKey;
  final String category;
  final double amount;
  final String note;
  final String status;
  final String? reviewNote;
}

class Rep {
  const Rep(this.uid, this.name,
      {this.assignedRetailers = const [], this.assignedDistricts = const []});
  final String uid;
  final String name;

  /// The customers whose bills and payments count towards this rep's target.
  final List<String> assignedRetailers;
  final List<String> assignedDistricts;
}

// ── Sales targets ───────────────────────────────────────────────────────────
/// A rep's target for a month, set on the web's Sales Target page.
class SalesTarget {
  const SalesTarget(this.invoice, this.payment, {this.carried = false});
  final double invoice;
  final double payment;

  /// Last month's target, still in force because this month has none yet.
  final bool carried;
}

String previousMonth(String ym) {
  final y = int.parse(ym.substring(0, 4)), m = int.parse(ym.substring(5, 7));
  return m == 1
      ? '${y - 1}-12'
      : '$y-${(m - 1).toString().padLeft(2, '0')}';
}

/// 'December 2026'
String fmtMonth(String ym) =>
    DateFormat('MMMM yyyy').format(DateTime.parse('$ym-01'));

String nextMonth(String ym) {
  final y = int.parse(ym.substring(0, 4)), m = int.parse(ym.substring(5, 7));
  return m == 12
      ? '${y + 1}-01'
      : '$y-${(m + 1).toString().padLeft(2, '0')}';
}

/// 'FY 2026-27' (April to March), as the web's Sales Target page saves it.
String financialYear(String ym) {
  final y = int.parse(ym.substring(0, 4)), m = int.parse(ym.substring(5, 7));
  final from = m >= 4 ? y : y - 1;
  return 'FY $from-${((from + 1) % 100).toString().padLeft(2, '0')}';
}

/// '4h 20m'
String fmtMinutes(int m) => m < 60 ? '${m}m' : '${m ~/ 60}h ${m % 60}m';

/// Last day of the month 'YYYY-MM'.
String monthEnd(String ym) => DateTime.utc(
        int.parse(ym.substring(0, 4)), int.parse(ym.substring(5, 7)) + 1, 0)
    .toIso8601String()
    .substring(0, 10);

/// Targets in force in [month], by rep uid (resolveTargets on web).
Map<String, SalesTarget> resolveTargets(
    Iterable<Map<String, dynamic>> docs, String month) {
  double value(Object? v) {
    final n = v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
    return n.isFinite && n > 0 ? n : 0;
  }

  final out = <String, SalesTarget>{};
  for (final m in [previousMonth(month), month]) {
    for (final d in docs.where((d) => d['month'] == m)) {
      out[_s(d['userId'])] = SalesTarget(
          value(d['invoiceTarget']), value(d['paymentTarget']),
          carried: m != month);
    }
  }
  return out;
}

/// What was achieved against a [SalesTarget].
class SalesAchieved {
  const SalesAchieved({required this.invoice, required this.payment});
  final double invoice;

  /// Null when the rules keep customers' payments from this rep.
  final double? payment;
}

/// The part of [byRetailer] (rupees per retailer id) that counts for [rep]:
/// their assigned retailers and everyone in their assigned districts. A blank
/// district matches nobody. The same rule as the web's salesAchieved.ts.
double repShare(Rep rep, Map<String, String> retailerDistricts,
    Map<String, double> byRetailer) {
  final ids = rep.assignedRetailers.toSet();
  final districts = {
    for (final d in rep.assignedDistricts)
      if (d.trim().isNotEmpty) d.trim().toLowerCase()
  };
  var total = 0.0;
  for (final e in byRetailer.entries) {
    final district = retailerDistricts[e.key];
    if (district == null) continue; // not a customer of this business
    if (ids.contains(e.key) || districts.contains(district.trim().toLowerCase())) {
      total += e.value;
    }
  }
  return total;
}

/// A payment as the targets count it: the month (YYYY-MM) and rupees.
typedef MonthPayment = (String, double);

/// Payments the web saves with "mark paid" carry no payment date, so the day
/// they were entered is used. An unreadable date counts in no month.
MonthPayment monthPayment(Map<String, dynamic> d) {
  final day =
      recordBusinessDay(d['paymentDate']) ?? recordBusinessDay(d['createdAt']);
  return (day == null ? '' : isoDay(day).substring(0, 7), dbl(d['amount']));
}

Map<String, double> paidByRetailer(
        Map<String, List<MonthPayment>> payments, String month) =>
    {
      for (final e in payments.entries)
        e.key: round2(e.value.fold<double>(
            0, (t, p) => p.$1 == month ? t + p.$2 : t))
    };

// ── Reports ─────────────────────────────────────────────────────────────────
/// A period in numbers, from one rep's own records.
class SalesReport {
  SalesReport(
      {required List<DaySession> sessions,
      required List<SalesVisit> visits,
      required List<SalesAttendance> attendance,
      required List<SalesExpense> expenses})
      : visitCount = visits.length,
        stores = storeCount(visits),
        // A rep who forgot to mark attendance still worked if they started.
        daysWorked = {
          for (final a in attendance)
            if (a.status == 'present' || a.status == 'half_day') a.dateKey,
          for (final s in sessions) s.dateKey,
        }.length,
        minutes = sessions.fold(0, (t, s) => t + (s.workedMinutes() ?? 0)),
        km = (sessions.fold<double>(
                        0, (t, s) => t + (s.distance(visits) ?? 0)) *
                    10)
                .round() /
            10,
        orders = visits.fold(0, (t, v) => t + (v.orderValue ?? 0)),
        collected = visits.fold(0, (t, v) => t + (v.collectedAmount ?? 0)),
        claimed = expenses
            .where((e) => e.status != 'rejected')
            .fold(0, (t, e) => t + e.amount),
        pending = expenses
            .where((e) => e.status == 'pending')
            .fold(0, (t, e) => t + e.amount),
        byDay = _count(visits.map((v) => v.dateKey)),
        byPurpose = Map.fromEntries(_count(visits.map((v) => v.purpose))
            .entries
            .toList()
          ..sort((a, b) => b.value.compareTo(a.value)));

  final int visitCount;
  final int stores;
  final int daysWorked;
  final int minutes;
  final double km;
  final double orders;
  final double collected;
  final double claimed;
  final double pending;
  final Map<String, int> byDay;
  final Map<String, int> byPurpose;

  /// Per day actually worked, so weekends do not count against the rep.
  double get visitsPerDay => daysWorked == 0 ? 0 : visitCount / daysWorked;

  static Map<String, int> _count(Iterable<String> keys) {
    final out = <String, int>{};
    for (final k in keys) {
      out[k] = (out[k] ?? 0) + 1;
    }
    return out;
  }
}
