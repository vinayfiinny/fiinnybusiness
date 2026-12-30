import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/tenant_path.dart';
import '../../core/audit.dart';
import '../../core/format.dart';
import '../../core/parse.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/models.dart';
import '../auth/auth_repository.dart';
import 'field_sales_models.dart';

/// Reads and writes the field-sales collections for the signed-in user's
/// tenant. firestore.rules let a rep touch only their own documents (every
/// rep query below filters salesExecutiveId == uid, or the rules reject it)
/// and let the tenant's admins/analysts see the whole team.
///
/// Queries use only equality / whereIn filters (salesExecutiveId, monthKey),
/// served by Firestore's automatic indexes — the same shape as the web.
class FieldSalesRepository {
  FieldSalesRepository(this._db, this._user);

  final FirebaseFirestore _db;
  final AppUser _user;

  String get uid => _user.uid;
  String get _name => _user.name.isNotEmpty
      ? _user.name
      : (_user.email.isNotEmpty ? _user.email : 'Sales');

  CollectionReference<Map<String, dynamic>> _col(String name) =>
      tenantCollection(_db, _user.tenantId, name);

  Stream<List<T>> _watch<T>(Query<Map<String, dynamic>> q,
          T Function(String id, Map<String, dynamic> d) parse) =>
      q.snapshots().map((s) => [for (final d in s.docs) parse(d.id, d.data())]);

  /// Rows with dateKey in [from]..[to], newest first.
  Stream<List<T>> _dated<T>(String coll, String from, String to, String? repId,
      T Function(String, Map<String, dynamic>) parse, String Function(T) key) {
    Query<Map<String, dynamic>> q = _col(coll);
    if (repId != null) q = q.where('salesExecutiveId', isEqualTo: repId);
    q = q.where('monthKey', whereIn: monthKeysBetween(from, to));
    return _watch(q, parse).map((rows) {
      final out = rows
          .where(
              (r) => key(r).compareTo(from) >= 0 && key(r).compareTo(to) <= 0)
          .toList()
        ..sort((a, b) => key(b).compareTo(key(a)));
      return out;
    });
  }

  // ── Streams (repId null = whole team; managers only) ──────────────────────
  Stream<List<DaySession>> sessions(String from, String to, String? repId) =>
      _dated(fsSessions, from, to, repId, DaySession.fromDoc, (r) => r.dateKey);
  Stream<List<SalesVisit>> visits(String from, String to, String? repId) =>
      _dated(fsVisits, from, to, repId, SalesVisit.fromDoc, (r) => r.dateKey);
  Stream<List<SalesAttendance>> attendance(
          String from, String to, String? repId) =>
      _dated(fsAttendance, from, to, repId, SalesAttendance.fromDoc,
          (r) => r.dateKey);
  Stream<List<SalesExpense>> expenses(String from, String to, String? repId) =>
      _dated(
          fsExpenses, from, to, repId, SalesExpense.fromDoc, (r) => r.dateKey);

  /// Targets in force in [month], live. The web keeps every tenant's targets,
  /// master included, under /tenants/{id}/.
  Stream<Map<String, SalesTarget>> targets(String month) => _db
      .collection('tenants')
      .doc(_user.tenantId)
      .collection('salesTargets')
      .where('month', whereIn: [month, previousMonth(month)])
      .snapshots()
      .map((s) => resolveTargets(s.docs.map((d) => d.data()), month));

  /// Admin: set a rep's target. The same document and fields as the web's
  /// Sales Target page, so the change shows there and on every other screen.
  Future<void> setTarget(
      Rep rep, String month, double invoice, double payment) async {
    await _settle(_db
        .collection('tenants')
        .doc(_user.tenantId)
        .collection('salesTargets')
        .doc('${rep.uid}_$month')
        .set({
      'userId': rep.uid,
      'userName': rep.name,
      'month': month,
      'financialYear': financialYear(month),
      'invoiceTarget': invoice,
      'paymentTarget': payment,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true)));
    logAudit(_db, _user,
        module: 'Worklist',
        action: 'Update',
        entityName: rep.name,
        description:
            'Sales target set for ${fmtMonth(month)} · Invoice: ${fmtInr(invoice)} · Payment: ${fmtInr(payment)}');
  }

  /// District of every customer, by id: decides whose target a sale counts for.
  ///
  /// Counter (POS) customers get a blank district, so they count for a rep only
  /// when assigned by name: they are not on a rep's customer list, and their
  /// payments sit on the bill, not in the payments record.
  Stream<Map<String, String>> retailerDistricts() =>
      _col('retailers').snapshots().map((s) => {
            for (final d in s.docs)
              d.id: d.data()['channel'] == 'pos' ? '' : str(d.data()['district'])
          });

  /// Live payments of these customers. Null when the rules do not let this
  /// person read them.
  Stream<Map<String, List<MonthPayment>>?> payments(List<String> retailerIds) {
    if (retailerIds.isEmpty) return Stream.value(const {});
    final out = StreamController<Map<String, List<MonthPayment>>?>();
    final rows = <String, List<MonthPayment>>{};
    final subs = [
      for (final id in retailerIds)
        _col('retailers').doc(id).collection('payments').snapshots().listen(
            (s) {
          rows[id] = [for (final d in s.docs) monthPayment(d.data())];
          if (rows.length == retailerIds.length) out.add({...rows});
        }, onError: (Object e, StackTrace st) {
          if (e is FirebaseException && e.code == 'permission-denied') {
            out.add(null);
          } else {
            out.addError(e, st);
          }
        })
    ];
    out.onCancel = () => Future.wait(subs.map((s) => s.cancel()));
    return out.stream;
  }

  Stream<List<SalesLead>> leads(String? repId) {
    Query<Map<String, dynamic>> q = _col(fsLeads);
    if (repId != null) q = q.where('salesExecutiveId', isEqualTo: repId);
    return _watch(q, SalesLead.fromDoc).map((rows) => rows
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));
  }

  /// Sales users of this tenant.
  Future<List<Rep>> reps() async {
    final s = await _db
        .collection('users')
        .where('tenantId', isEqualTo: _user.tenantId)
        .where('role', isEqualTo: 'sales')
        .get();
    final out = [
      for (final d in s.docs)
        Rep(
            d.id,
            [
              d.data()['name'],
              d.data()['displayName'],
              d.data()['username'],
              d.data()['email']
            ]
                .whereType<String>()
                .firstWhere((v) => v.isNotEmpty, orElse: () => d.id),
            assignedRetailers: _strings(d.data()['assignedRetailers']),
            assignedDistricts: _strings(d.data()['assignedDistricts']))
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  // ── Rep actions ───────────────────────────────────────────────────────────
  /// Opens a session and marks the day present. [marked] is today's attendance
  /// so far: a half day stays a half day when the rep starts again.
  Future<void> startDay(GeoFix fix, {String? marked}) async {
    final day = istDateKey();
    final batch = _db.batch();
    batch.set(_col(fsSessions).doc(), {
      'salesExecutiveId': uid,
      'salesExecutiveName': _name,
      'dateKey': day,
      'monthKey': day.substring(0, 7),
      'status': 'open',
      'startedAt': FieldValue.serverTimestamp(),
      'startedAtMs': DateTime.now().millisecondsSinceEpoch,
      'startLocation': fix.toMap(),
      'trackPoints': <Object>[],
      'visitCount': 0,
      'distanceKm': null,
    });
    if (marked != 'present' && marked != 'half_day') {
      batch.set(_col(fsAttendance).doc('${uid}_$day'),
          _attendance(uid, _name, day, 'present'), SetOptions(merge: true));
    }
    await _settle(batch.commit());
  }

  Future<void> addTrackPoint(String sessionId, GeoFix fix) =>
      _col(fsSessions).doc(sessionId).update({
        'trackPoints': FieldValue.arrayUnion([
          {
            'lat': fix.lat,
            'lng': fix.lng,
            'at': DateTime.now().millisecondsSinceEpoch,
            'accuracy': fix.accuracy,
          }
        ]),
      });

  /// Close an earlier day that was never ended. The real end time and place are
  /// unknown, so both stay empty (closeForgottenDay on web).
  Future<void> closeForgottenDay(DaySession s, List<SalesVisit> visits) =>
      _settle(_col(fsSessions).doc(s.id).update({
        'status': 'closed',
        'endedAt': null,
        'endLocation': null,
        'distanceKm': pathDistanceKm(s.path(visits)),
      }));

  Future<double> endDay(
      DaySession s, List<SalesVisit> visits, GeoFix? fix) async {
    final now = DateTime.now();
    final km = pathDistanceKm(s.path(visits, endFix: fix, endAt: now));
    await _settle(_col(fsSessions).doc(s.id).update({
      'status': 'closed',
      'endedAt': FieldValue.serverTimestamp(),
      'endedAtMs': now.millisecondsSinceEpoch,
      'endLocation': fix?.toMap(),
      'distanceKm': km,
    }));
    return km;
  }

  /// One batch: the visit, the open day's count and route point, and the lead.
  /// [store] is a shop first entered during this visit; it is saved as the
  /// rep's lead at the same location. [placeLead] also gives an existing lead
  /// that has no location this one.
  Future<void> logVisit({
    required DaySession? session,
    required bool isLead,
    String? partyId,
    required String partyName,
    String partyArea = '',
    NewStore? store,
    bool placeLead = false,
    required String purpose,
    String? leadStatus,
    double? orderValue,
    double? collectedAmount,
    String notes = '',
    String? followUpDate,
    GeoFix? fix,
  }) async {
    final now = DateTime.now();
    final day = istDateKey(now);
    final batch = _db.batch();
    final storeRef = store == null ? null : _col(fsLeads).doc();
    batch.set(_col(fsVisits).doc(), {
      'salesExecutiveId': uid,
      'salesExecutiveName': _name,
      'sessionId': session?.id,
      'dateKey': day,
      'monthKey': day.substring(0, 7),
      'partyType': isLead ? 'lead' : 'customer',
      'partyId': storeRef?.id ?? partyId,
      'partyName': partyName.trim(),
      'partyArea': partyArea.trim(),
      'purpose': purpose,
      'leadStatus': isLead ? leadStatus : null,
      'orderValue': orderValue,
      'collectedAmount': collectedAmount,
      'notes': notes.trim(),
      'followUpDate': followUpDate,
      'location': fix?.toMap(),
      'visitedAt': FieldValue.serverTimestamp(),
      'visitedAtMs': now.millisecondsSinceEpoch,
    });
    if (session != null && session.isOpen) {
      batch.update(_col(fsSessions).doc(session.id), {
        'visitCount': FieldValue.increment(1),
        if (fix != null)
          'trackPoints': FieldValue.arrayUnion([
            {
              'lat': fix.lat,
              'lng': fix.lng,
              'at': now.millisecondsSinceEpoch,
              'accuracy': fix.accuracy,
            }
          ]),
      });
    }
    if (storeRef != null) {
      batch.set(storeRef, {
        ..._lead(store!, leadStatus ?? 'new', notes, fix, session),
        'lastVisitAt': FieldValue.serverTimestamp(),
      });
    } else if (isLead) {
      batch.update(_col(fsLeads).doc(partyId), {
        if (leadStatus != null) 'status': leadStatus,
        if (placeLead && fix != null) 'location': fix.toMap(),
        'lastVisitAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
    await _settle(batch.commit());
  }

  Map<String, Object?> _lead(NewStore x, String status, String notes,
          GeoFix? fix, DaySession? session) =>
      {
        'salesExecutiveId': uid,
        'salesExecutiveName': _name,
        'name': x.name.trim(),
        'contactPerson': x.contactPerson.trim(),
        'phone': x.phone.trim(),
        'area': x.area.trim(),
        'status': status,
        'notes': notes.trim(),
        'active': true,
        'location': fix?.toMap(),
        'sessionId': session?.id,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  Future<void> createLead(NewStore store,
          {String status = 'new',
          String notes = '',
          GeoFix? fix,
          DaySession? session}) =>
      _settle(
          _col(fsLeads).add(_lead(store, status, notes, fix, session)));

  Future<void> updateLead(String id, Map<String, Object?> changes) =>
      _settle(_col(fsLeads)
          .doc(id)
          .update({...changes, 'updatedAt': FieldValue.serverTimestamp()}));

  /// Manager: hand a lead to another rep of the same business.
  Future<void> reassignLead(String id, Rep to) => _col(fsLeads).doc(id).update({
        'salesExecutiveId': to.uid,
        'salesExecutiveName': to.name,
        'updatedAt': FieldValue.serverTimestamp(),
      });

  Map<String, Object?> _attendance(
          String repId, String repName, String day, String status) =>
      {
        'salesExecutiveId': repId,
        'salesExecutiveName': repName,
        'dateKey': day,
        'monthKey': day.substring(0, 7),
        'status': status,
        'updatedBy': uid,
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// Mark own attendance, or (manager) correct a rep's, on any date. One
  /// document per rep per day, so every view reads the corrected status.
  Future<void> markAttendance(
          String repId, String repName, String day, String status) =>
      _settle(_col(fsAttendance).doc('${repId}_$day').set(
          _attendance(repId, repName, day, status), SetOptions(merge: true)));

  Future<void> fileExpense(
          String day, String category, double amount, String note) =>
      _settle(_col(fsExpenses).add({
        'salesExecutiveId': uid,
        'salesExecutiveName': _name,
        'dateKey': day,
        'monthKey': day.substring(0, 7),
        'category': category,
        'amount': amount,
        'note': note.trim(),
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
      }));

  /// Correct a claim that is still pending. (The rules refuse any other.)
  Future<void> updateExpense(String id, String day, String category,
          double amount, String note) =>
      _settle(_col(fsExpenses).doc(id).update({
        'dateKey': day,
        'monthKey': day.substring(0, 7),
        'category': category,
        'amount': amount,
        'note': note.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }));

  Future<void> deleteExpense(String id) => _col(fsExpenses).doc(id).delete();

  /// Manager: approve or reject a claim.
  Future<void> reviewExpense(String id, bool approve, [String note = '']) =>
      _col(fsExpenses).doc(id).update({
        'status': approve ? 'approved' : 'rejected',
        'reviewedBy': uid,
        'reviewedAt': FieldValue.serverTimestamp(),
        'reviewNote': note.trim().isEmpty ? null : note.trim(),
      });
}

List<String> _strings(Object? v) => v is List
    ? [
        for (final e in v)
          if (e is String && e.isNotEmpty) e
      ]
    : const [];

/// What a rep types about a shop that is not in the system yet.
class NewStore {
  const NewStore(
      {required this.name,
      this.contactPerson = '',
      this.phone = '',
      this.area = ''});
  final String name;
  final String contactPerson;
  final String phone;
  final String area;
}

/// Wait for a write, but not forever. Firestore applies it on the phone at once
/// and uploads it when it can; offline, its future stays pending until then and
/// would leave the button spinning. A refused write still throws.
Future<void> _settle(Future<Object?> write) =>
    write.then<void>((_) {}).timeout(const Duration(seconds: 8),
        onTimeout: () {});

final fieldSalesRepositoryProvider = Provider<FieldSalesRepository?>((ref) {
  final user = ref.watch(appUserProvider).valueOrNull;
  if (user == null || user.tenantId.isEmpty) return null;
  return FieldSalesRepository(ref.watch(firestoreProvider), user);
});

/// (from, to, repId). For a rep, repId is always their own uid.
typedef FsRange = (String, String, String?);

final fsSessionsProvider = StreamProvider.autoDispose
    .family<List<DaySession>, FsRange>((ref, r) =>
        ref.watch(fieldSalesRepositoryProvider)?.sessions(r.$1, r.$2, r.$3) ??
        Stream.value(const []));
final fsVisitsProvider = StreamProvider.autoDispose
    .family<List<SalesVisit>, FsRange>((ref, r) =>
        ref.watch(fieldSalesRepositoryProvider)?.visits(r.$1, r.$2, r.$3) ??
        Stream.value(const []));
final fsAttendanceProvider = StreamProvider.autoDispose
    .family<List<SalesAttendance>, FsRange>((ref, r) =>
        ref.watch(fieldSalesRepositoryProvider)?.attendance(r.$1, r.$2, r.$3) ??
        Stream.value(const []));
final fsExpensesProvider = StreamProvider.autoDispose
    .family<List<SalesExpense>, FsRange>((ref, r) =>
        ref.watch(fieldSalesRepositoryProvider)?.expenses(r.$1, r.$2, r.$3) ??
        Stream.value(const []));
final fsLeadsProvider = StreamProvider.autoDispose
    .family<List<SalesLead>, String?>((ref, repId) =>
        ref.watch(fieldSalesRepositoryProvider)?.leads(repId) ??
        Stream.value(const []));
final fsRepsProvider = FutureProvider.autoDispose<List<Rep>>((ref) async =>
    await ref.watch(fieldSalesRepositoryProvider)?.reps() ?? const []);
final fsTargetsProvider = StreamProvider.autoDispose
    .family<Map<String, SalesTarget>, String>((ref, month) =>
        ref.watch(fieldSalesRepositoryProvider)?.targets(month) ??
        Stream.value(const {}));

final _districtsProvider = StreamProvider.autoDispose<Map<String, String>>(
    (ref) =>
        ref.watch(fieldSalesRepositoryProvider)?.retailerDistricts() ??
        Stream.value(const {}));

/// Whose achievement this person sees: the whole team for an admin or analyst,
/// only themselves for a rep.
final _achieversProvider =
    Provider.autoDispose<AsyncValue<List<Rep>>>((ref) {
  final user = ref.watch(appUserProvider).valueOrNull;
  if (user == null) return const AsyncValue.loading();
  if (user.can.canViewPayments) return ref.watch(fsRepsProvider);
  return AsyncValue.data([
    Rep(user.uid, user.name,
        assignedRetailers: user.assignedRetailers,
        assignedDistricts: user.assignedDistricts)
  ]);
});

/// The customers that count for any of them, as one string so that an edit to a
/// customer that changes nobody's list does not reload every payment.
final _customerIdsProvider = Provider.autoDispose<String?>((ref) {
  final reps = ref.watch(_achieversProvider).valueOrNull;
  final districts = ref.watch(_districtsProvider).valueOrNull;
  if (reps == null || districts == null) return null;
  return ([
    for (final id in districts.keys)
      if (reps.any((r) => repShare(r, districts, {id: 1}) > 0)) id
  ]..sort())
      .join('/');
});

final _paymentsProvider =
    StreamProvider.autoDispose<Map<String, List<MonthPayment>>?>((ref) {
  final repo = ref.watch(fieldSalesRepositoryProvider);
  final ids = ref.watch(_customerIdsProvider);
  if (repo == null || ids == null) return const Stream.empty();
  return repo.payments(ids.isEmpty ? const [] : ids.split('/'));
});

/// Achieved in [month], by rep uid. Live, and counted exactly as the web's
/// Sales Targets and Team Performance pages do (src/utils/salesAchieved.ts).
final fsAchievedProvider = Provider.autoDispose
    .family<AsyncValue<Map<String, SalesAchieved>>, String>((ref, month) {
  final reps = ref.watch(_achieversProvider);
  final districts = ref.watch(_districtsProvider);
  final bills = ref.watch(billsProvider);
  final payments = ref.watch(_paymentsProvider);
  for (final AsyncValue<Object?> v in [reps, districts, bills, payments]) {
    if (v.hasError && !v.hasValue) {
      return AsyncValue.error(v.error!, v.stackTrace ?? StackTrace.empty);
    }
  }
  if (!reps.hasValue ||
      !districts.hasValue ||
      !bills.hasValue ||
      !payments.hasValue) {
    return const AsyncValue.loading();
  }
  final invoiced = invoicedByRetailer(bills.value!, month);
  final rows = payments.value;
  final paid = rows == null ? null : paidByRetailer(rows, month);
  return AsyncValue.data({
    for (final r in reps.value!)
      r.uid: SalesAchieved(
          invoice: repShare(r, districts.value!, invoiced),
          payment:
              paid == null ? null : repShare(r, districts.value!, paid)),
  });
});

/// Net sales billed in [month] per customer. Online orders are not a rep's
/// sales; the web leaves them out too.
Map<String, double> invoicedByRetailer(Iterable<Bill> bills, String month) {
  final out = <String, double>{};
  for (final b in bills) {
    final id = b.retailerId;
    if (id == null || b.channel == Channel.online) continue;
    if (isoDay(b.date).substring(0, 7) != month) continue;
    out[id] = (out[id] ?? 0) + b.netSales;
  }
  return out;
}
