import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishidukan_erp/app/theme.dart';
import 'package:krishidukan_erp/features/auth/auth_repository.dart';
import 'package:krishidukan_erp/features/customers/customer.dart';
import 'package:krishidukan_erp/features/customers/customers_repository.dart';
import 'package:krishidukan_erp/features/field_sales/day_sessions.dart';
import 'package:krishidukan_erp/features/field_sales/field_sales_models.dart';
import 'package:krishidukan_erp/features/field_sales/field_sales_repository.dart';
import 'package:krishidukan_erp/features/field_sales/field_sales_screen.dart';
import 'package:krishidukan_erp/features/field_sales/location_service.dart';
import 'package:krishidukan_erp/features/field_sales/sales_team_screen.dart';
import 'package:krishidukan_erp/features/field_sales/store_screen.dart';

/// Renders both Field Sales screens with fixed data (no Firebase) and checks
/// what each person sees, on a normal and a small phone.

const _rep = AppUser(
  uid: 'rep1',
  email: 'rep@example.com',
  name: 'Suresh Patil',
  role: 'sales',
  tenantId: 'tenant_agri',
  businessName: 'Agri Mass',
);

final _today = istDateKey();
final _now = Timestamp.now();

final _sessions = [
  DaySession.fromDoc('s1', {
    'salesExecutiveId': 'rep1',
    'salesExecutiveName': 'Suresh Patil',
    'dateKey': _today,
    'status': 'open',
    'startedAt': _now,
    'startLocation': {'lat': 19.99, 'lng': 73.78, 'accuracy': 8},
    'visitCount': 2,
  }),
  DaySession.fromDoc('s0', {
    'salesExecutiveId': 'rep2',
    'salesExecutiveName': 'Anil Jadhav with a rather long name for small phones',
    'dateKey': istDaysAgo(1),
    'status': 'closed',
    'startedAt': _now,
    'endedAt': _now,
    'startLocation': {'lat': 19.99, 'lng': 73.78},
    'endLocation': {'lat': 20.05, 'lng': 73.80},
    'distanceKm': 42.5,
    'visitCount': 6,
  }),
];

final _visits = [
  SalesVisit.fromDoc('v1', {
    'salesExecutiveId': 'rep1',
    'salesExecutiveName': 'Suresh Patil',
    'sessionId': 's1',
    'dateKey': _today,
    'partyType': 'customer',
    'partyId': 'r1',
    'partyName': 'Shree Krishi Seva Kendra, Pimpalgaon Baswant',
    'purpose': 'order',
    'orderValue': 18500,
    'collectedAmount': 5000,
    'notes': 'Wants 20 bags urea next week.',
    'followUpDate': istDaysAgo(-3),
    'location': {'lat': 20.0, 'lng': 73.79},
    'visitedAt': _now,
  }),
  SalesVisit.fromDoc('v2', {
    'salesExecutiveId': 'rep1',
    'salesExecutiveName': 'Suresh Patil',
    'sessionId': 's1',
    'dateKey': _today,
    'partyType': 'lead',
    'partyId': 'l1',
    'partyName': 'New Agro Centre',
    'purpose': 'new_pitch',
    'leadStatus': 'interested',
    'visitedAt': _now,
  }),
];

final _leads = [
  SalesLead.fromDoc('l1', {
    'salesExecutiveId': 'rep1',
    'salesExecutiveName': 'Suresh Patil',
    'name': 'New Agro Centre',
    'contactPerson': 'Ramesh',
    'phone': '9800000000',
    'area': 'Niphad',
    'status': 'interested',
    'active': true,
  }),
];

final _expenses = [
  SalesExpense.fromDoc('e1', {
    'salesExecutiveId': 'rep1',
    'salesExecutiveName': 'Suresh Patil',
    'dateKey': _today,
    'category': 'fuel',
    'amount': 350,
    'note': 'Petrol',
    'status': 'pending',
  }),
];

/// GPS that answers as told, and records what would have been saved.
class _Gps extends LocationService {
  _Gps(this.answers);
  final List<LocationResult> answers;
  @override
  Future<LocationResult> acquire({Duration timeout = Duration.zero}) async =>
      answers.length > 1 ? answers.removeAt(0) : answers.first;
  @override
  Stream<GeoFix> track() => const Stream.empty();
}

class _Repo implements FieldSalesRepository {
  final started = <(GeoFix, String?)>[];
  final logged = <({NewStore? store, GeoFix? fix, bool isLead, String? partyId, String? session})>[];
  @override
  String get uid => 'rep1';
  @override
  Future<void> startDay(GeoFix fix, {String? marked}) async => started.add((fix, marked));
  @override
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
  }) async =>
      logged.add((store: store, fix: fix, isLead: isLead, partyId: partyId, session: session?.id));
  final saved = <(String, Object?)>[];
  @override
  Future<void> setTarget(Rep rep, String month, double invoice, double payment) async =>
      saved.add(('target', (rep.uid, month, invoice, payment)));
  @override
  Future<void> updateLead(String id, Map<String, Object?> changes) async => saved.add((id, changes));
  @override
  Future<void> updateExpense(String id, String day, String category, double amount, String note) async =>
      saved.add((id, (day, category, amount, note)));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _shop = LocationResult.found(GeoFix(20.01, 73.79, 12));

Widget _app(Widget home, AppUser user,
        {List<DaySession>? sessions, _Repo? repo, _Gps? gps, String? marked}) => ProviderScope(
      overrides: [
        authStateProvider.overrideWith((ref) => Stream.value(null)),
        appUserProvider.overrideWith((ref) => Stream.value(user)),
        fieldSalesRepositoryProvider.overrideWithValue(repo),
        locationServiceProvider.overrideWithValue(gps ?? _Gps([_shop])),
        mapTilesProvider.overrideWithValue(false),
        fsTargetsProvider.overrideWith((ref, _) => Stream.value(const {'rep1': SalesTarget(200000, 150000)})),
        fsAchievedProvider.overrideWith((ref, _) => const AsyncValue.data({
              'rep1': SalesAchieved(invoice: 130000, payment: null),
              'rep2': SalesAchieved(invoice: 0, payment: 40000),
            })),
        customersProvider.overrideWith((ref) => Stream.value(const [
              Customer(id: 'r1', name: 'Shree Krishi Seva Kendra', phone: '9800000001', district: 'Nashik'),
            ])),
        fsSessionsProvider.overrideWith((ref, _) => Stream.value(sessions ?? _sessions)),
        fsVisitsProvider.overrideWith((ref, _) => Stream.value(_visits)),
        fsLeadsProvider.overrideWith((ref, _) => Stream.value(_leads)),
        fsExpensesProvider.overrideWith((ref, _) => Stream.value(_expenses)),
        fsAttendanceProvider.overrideWith((ref, _) => Stream.value([
              if (marked != null)
                SalesAttendance.fromDoc('a1', {'salesExecutiveId': 'rep1', 'salesExecutiveName': 'Suresh Patil', 'dateKey': _today, 'status': marked}),
            ])),
        fsRepsProvider.overrideWith((ref) async => const [Rep('rep1', 'Suresh Patil'), Rep('rep2', 'Anil Jadhav')]),
      ],
      child: MaterialApp(theme: buildTheme(), home: Scaffold(body: home)),
    );

Future<void> _openTab(WidgetTester tester, String name) async {
  final tab = find.widgetWithText(Tab, name);
  await tester.ensureVisible(tab);
  await tester.pumpAndSettle();
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

/// For when a spinner is showing, which pumpAndSettle would wait on forever.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

void _smallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(640, 1136);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
}

void main() {
  for (final (label, size, ratio) in [('normal phone', const Size(1080, 2400), 2.6), ('320dp phone', const Size(640, 1136), 2.0)]) {
    testWidgets('rep workspace on a $label', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(const FieldSalesScreen(), _rep));
      await tester.pumpAndSettle();

      expect(find.textContaining('Day in progress'), findsOneWidget);
      expect(find.text('End day'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Shree Krishi Seva Kendra, Pimpalgaon Baswant'), 200,
          scrollable: find.byType(Scrollable).last);
      for (final t in ['Daily sessions', 'Targets', 'Leads', 'Attendance', 'Expenses', 'Reports', 'Today']) {
        await tester.ensureVisible(find.text(t));
        await tester.tap(find.text(t));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('owner Sales Team on a $label', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(const SalesTeamScreen(), _rep));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('On field'), 100, scrollable: find.byType(Scrollable).last);
      for (final t in ['Daily sessions', 'Targets', 'Visits', 'Leads', 'Expenses (1)', 'Attendance', 'Overview']) {
        await tester.ensureVisible(find.text(t));
        await tester.tap(find.text(t));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text('Expenses (1)'));
      await tester.tap(find.text('Expenses (1)'));
      await tester.pumpAndSettle();
      // No repository in this test, so the claim shows without Approve/Reject.
      expect(find.textContaining('Fuel'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Log visit and Add lead forms fit a 320dp phone', (tester) async {
    tester.view.physicalSize = const Size(640, 1136);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Log visit'));
    await tester.pumpAndSettle();
    expect(find.text('Shree Krishi Seva Kendra'), findsOneWidget);
    await tester.tap(find.text('Lead').last);
    await tester.pumpAndSettle();
    expect(find.text('New Agro Centre'), findsOneWidget);
    expect(find.text('Lead status'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await _openTab(tester, 'Leads');
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('Shop / business name *'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('two closed sessions on one day: Today shows the latest', (tester) async {
    DaySession closed(String id, int hour, double km) => DaySession.fromDoc(id, {
          'salesExecutiveId': 'rep1',
          'salesExecutiveName': 'Suresh Patil',
          'dateKey': _today,
          'status': 'closed',
          'startedAt': Timestamp.fromDate(DateTime.now().subtract(Duration(hours: hour))),
          'endedAt': Timestamp.fromDate(DateTime.now().subtract(Duration(hours: hour - 1))),
          'distanceKm': km,
        });
    // Store order is arbitrary; the older session comes first here on purpose.
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep,
        sessions: [closed('old', 6, 3.0), closed('new', 2, 39.7)]));
    await tester.pumpAndSettle();
    expect(find.textContaining('39.7 km'), findsOneWidget);
    expect(find.textContaining('· 3.0 km'), findsNothing);
  });

  testWidgets('the day does not start without a location', (tester) async {
    final repo = _Repo();
    final gps = _Gps([
      const LocationResult.failed(LocationIssue.denied),
      const LocationResult.failed(LocationIssue.serviceOff),
      _shop,
    ]);
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep,
        sessions: const [], repo: repo, gps: gps, marked: 'half_day'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start day'));
    await _frames(tester);
    expect(find.text('Day not started'), findsOneWidget);
    expect(find.text(LocationIssue.denied.message), findsOneWidget);
    expect(find.text('Save without location'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await _frames(tester);
    expect(repo.started, isEmpty);

    await tester.tap(find.text('Start day'));
    await _frames(tester);
    expect(find.text('Open settings'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await _frames(tester);
    expect(repo.started.single.$1.lat, 20.01);
    // The half day already marked is passed on, so it is not reset.
    expect(repo.started.single.$2, 'half_day');
  });

  testWidgets('a new store is saved with the fetched location', (tester) async {
    tester.view.physicalSize = const Size(640, 1136);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep, repo: repo));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log visit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New store'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Shop / business name *'), 'Om Agro');
    await tester.enterText(find.widgetWithText(TextField, 'Contact person'), 'Ravi 22');
    await tester.enterText(find.widgetWithText(TextField, 'Phone'), 'call +91 98765 43210');
    final sheet = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Fetch location'), 150, scrollable: sheet);
    await tester.tap(find.text('Fetch location'));
    await tester.pumpAndSettle();
    expect(find.textContaining('20.01000, 73.79000'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Save visit'), 150, scrollable: sheet);
    await tester.ensureVisible(find.text('Save visit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save visit'));
    await tester.pumpAndSettle();
    final saved = repo.logged.single;
    expect((saved.store!.name, saved.fix!.lng, saved.isLead), ('Om Agro', 73.79, true));
    expect((saved.store!.contactPerson, saved.store!.phone), ('Ravi ', '9876543210'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a bad phone, name or amount cannot be saved', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep, repo: repo));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log visit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New store'));
    await tester.pumpAndSettle();
    final name = find.widgetWithText(TextField, 'Shop / business name *');
    final phone = find.widgetWithText(TextField, 'Phone');
    final sheet = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    VoidCallback? save() => tester
        .widgetList<FilledButton>(find.descendant(of: find.byType(BottomSheet), matching: find.byType(FilledButton), skipOffstage: false))
        .last
        .onPressed;
    await tester.enterText(name, '123');
    await tester.enterText(phone, '98765');
    await tester.pump();
    expect(find.textContaining('with at least 2 characters'), findsOneWidget);
    expect(find.textContaining('10-digit mobile number that starts'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Save visit'), 150, scrollable: sheet);
    expect(save(), isNull);
    final collected = find.widgetWithText(TextField, 'Collected', skipOffstage: false);
    await tester.ensureVisible(collected);
    await tester.enterText(collected, '-500');
    await tester.enterText(collected, '99999999999');
    expect(tester.widget<TextField>(collected).controller!.text, '');
    await tester.enterText(collected, '1,00,00,001');
    await tester.pump();
    expect(find.textContaining('Enter an amount up to'), findsOneWidget);
    await tester.scrollUntilVisible(name, -150, scrollable: sheet);
    await tester.enterText(name, 'Om Agro');
    await tester.enterText(phone, '');
    await tester.scrollUntilVisible(find.text('Save visit'), 150, scrollable: sheet);
    expect(save(), isNull, reason: 'the amount is still too high');
    await tester.ensureVisible(collected);
    await tester.enterText(collected, '1,500.50');
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Save visit'), 150, scrollable: sheet);
    expect(save(), isNotNull);
    expect(repo.logged, isEmpty);
  });

  testWidgets('a session opens on its map and numbered stops', (tester) async {
    tester.view.physicalSize = const Size(640, 1136);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const SalesTeamScreen(), _rep));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Daily sessions'));
    await tester.tap(find.text('Daily sessions'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('· Suresh Patil'));
    await tester.pumpAndSettle();
    expect(find.byType(DaySessionScreen), findsOneWidget);
    expect(find.text('S'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.textContaining('2 stores'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('attendance shows the day with its sessions and stores', (tester) async {
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep, marked: 'present'));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Attendance');
    expect(find.textContaining('New Agro Centre'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    expect(find.text(fmtMonth(previousMonth(_today.substring(0, 7)))), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a rep sees targets with what is achieved', (tester) async {
    _smallPhone(tester);
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Targets');
    expect(find.textContaining('₹1.3L'), findsOneWidget);
    expect(find.text('65%'), findsOneWidget);
    expect(find.text('₹70K to go'), findsOneWidget);
    // Payment falls back to the rep's own collections: 5,000 of 1,50,000.
    expect(find.text('3%'), findsOneWidget);
    expect(find.byTooltip('Edit target'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an admin edits a target', (tester) async {
    _smallPhone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(const SalesTeamScreen(), _rep, repo: repo));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Targets');
    await tester.tap(find.byTooltip('Edit target').first);
    await tester.pumpAndSettle();
    expect(find.text('200000'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Invoice target'), '250000');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(repo.saved.single, ('target', ('rep1', _today.substring(0, 7), 250000.0, 150000.0)));
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leads can be searched, opened and edited', (tester) async {
    _smallPhone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep, repo: repo));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Leads');
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No matching leads.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'niphad');
    await tester.pumpAndSettle();
    await tester.tap(find.text('New Agro Centre'));
    await tester.pumpAndSettle();
    expect(find.byType(StoreScreen), findsOneWidget);
    expect(find.text('9800000000'), findsOneWidget);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Shop / business name *'), 'New Agro Centre 2');
    final sheet = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Save changes'), 150, scrollable: sheet);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final (id, changes) = repo.saved.single;
    expect(id, 'l1');
    expect((changes! as Map)['name'], 'New Agro Centre 2');
    expect((changes as Map)['phone'], '9800000000');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a visit is logged from the shop itself', (tester) async {
    _smallPhone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep, repo: repo));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Leads');
    await tester.tap(find.text('New Agro Centre'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Log visit').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log visit').last);
    await tester.pumpAndSettle();
    final sheet = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Save visit'), 150, scrollable: sheet);
    await tester.ensureVisible(find.text('Save visit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save visit'));
    await tester.pumpAndSettle();
    final v = repo.logged.single;
    expect((v.isLead, v.partyId, v.session, v.fix!.lat), (true, 'l1', 's1', 20.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pending claim can be corrected', (tester) async {
    _smallPhone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep, repo: repo));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Expenses');
    final list = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.byTooltip('Edit'), 150, scrollable: list);
    await tester.ensureVisible(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Edit claim'), findsOneWidget);
    await tester.enterText(find.text('350'), '420');
    await tester.ensureVisible(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(repo.saved.single, ('e1', (_today, 'fuel', 420.0, 'Petrol')));
    expect(find.text('New expense claim'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reports add up the period', (tester) async {
    _smallPhone(tester);
    await tester.pumpWidget(_app(const FieldSalesScreen(), _rep));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Reports');
    expect(find.text('Days worked'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Order booking'), 200, scrollable: find.byType(Scrollable).last);
    expect(tester.takeException(), isNull);
  });
}
