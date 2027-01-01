import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishidukan_erp/app/theme.dart';
import 'package:krishidukan_erp/core/brand.dart';
import 'package:krishidukan_erp/core/install_info.dart';
import 'package:krishidukan_erp/features/auth/install_watcher.dart';
import 'package:krishidukan_erp/features/support/support_models.dart';
import 'package:krishidukan_erp/features/support/support_repository.dart';
import 'package:krishidukan_erp/features/support/support_screen.dart';

class _Repo implements SupportRepository {
  _Repo([this.answer]);
  final Future<bool> Function()? answer;
  final sent = <(String, String, String, String)>[];
  final installs = <InstallInfo?>[];
  @override
  Future<bool> create(
      {required String subject,
      required String category,
      required String description,
      required String priority,
      InstallInfo? install}) {
    installs.add(install);
    sent.add((subject, category, description, priority));
    return answer?.call() ?? Future.value(true);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

const _phone = InstallInfo(
    installId: '0f8fad5b-d9cb-469f-a165-70867728950e',
    version: '2.1.4',
    build: 142,
    device: 'Samsung SM-A125F',
    os: 'Android 13',
    commit: 'a1b2c3d4');

final _tickets = [
  SupportTicket(
      id: 'a',
      subject: 'GPS stays at zero km after I start the day from the market',
      category: fieldSalesCategory,
      description: 'I walked 3 km but it shows zero.',
      priority: 'urgent',
      status: 'in_progress',
      adminResponse: 'Turn on precise location, then start again.',
      createdAt: DateTime(2026, 12, 20, 9)),
  SupportTicket(
      id: 'b',
      subject: 'Add a report',
      category: 'Feature Request',
      description: 'A report by village would help.',
      priority: 'low',
      status: 'closed',
      createdAt: DateTime(2026, 12, 1, 9)),
];

Widget _app(Widget home,
        {_Repo? repo, Stream<List<SupportTicket>>? tickets}) =>
    ProviderScope(
      overrides: [
        supportRepositoryProvider.overrideWithValue(repo ?? _Repo()),
        myTicketsProvider
            .overrideWith((ref) => tickets ?? Stream.value(_tickets)),
        installInfoProvider.overrideWith((ref) async => _phone),
      ],
      child: MaterialApp(theme: buildTheme(), home: home),
    );

Future<void> _small(WidgetTester tester) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _tapSend(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Send ticket'));
  await tester.pump();
  await tester.tap(find.text('Send ticket'));
  await tester.pump();
}

final _subject = find.widgetWithText(TextField, 'Subject *');
final _description = find.widgetWithText(TextField, 'What happened? *');

void main() {
  test('the document matches what firestore.rules accepts', () {
    final d = newTicketDoc(
        subject: '  GPS fails ',
        category: fieldSalesCategory,
        description: ' Nothing happens ',
        priority: 'high',
        tenantId: 't',
        businessName: '',
        userId: 'u',
        userName: '',
        userEmail: 'u@example.com',
        userRole: 'sales');
    expect(d['status'], 'open');
    expect(d['subject'], 'GPS fails');
    expect(d['description'], 'Nothing happens');
    expect(d['businessName'], 't');
    expect(d['userName'], 'Member');
    expect(d.containsKey('adminResponse'), isFalse);
    expect(d['createdAt'], isNotNull);
    expect(ticketCategories, contains(fieldSalesCategory));
  });

  test('a ticket keeps the build and phone it was raised on', () {
    Map<String, dynamic> doc(InstallInfo? install) => newTicketDoc(
        subject: 'GPS',
        category: 'Other',
        description: 'x',
        priority: 'low',
        tenantId: 't',
        businessName: 'T',
        userId: 'u',
        userName: 'U',
        userEmail: '',
        userRole: 'sales',
        install: install);
    expect(doc(_phone)['client'], {
      'app': Brand.appId,
      'version': '2.1.4',
      'build': 142,
      'commit': 'a1b2c3d4',
      'device': 'Samsung SM-A125F',
      'os': 'Android 13',
    });
    expect(doc(null).containsKey('client'), isFalse);
  });

  test('unknown or missing values never break the list', () {
    final t = SupportTicket.fromDoc('x', {'status': 'odd', 'priority': 3});
    expect((t.status, t.priority, t.subject), ('open', 'medium', ''));
    final sorted = [..._tickets.reversed, t]..sort(newestFirst);
    expect(sorted.map((x) => x.id), ['x', 'a', 'b']);
  });

  test('empty, too short and symbol-only text is refused', () {
    for (final s in ['', '   ', 'ab', '12345', '!!!']) {
      expect(subjectProblem(s), isNotNull, reason: s);
    }
    expect(subjectProblem('मदत हवी'), isNull);
    expect(descriptionProblem('short'), isNotNull);
    expect(descriptionProblem('1234567890123'), isNotNull);
    expect(descriptionProblem('It does not open'), isNull);
    expect(descriptionProblem('x' * (ticketDescriptionMax + 1)), isNotNull);
  });

  testWidgets('list shows status and reply, and opens the ticket',
      (tester) async {
    await _small(tester);
    await tester.pumpWidget(_app(const SupportScreen()));
    await tester.pumpAndSettle();
    expect(find.text('In Progress'), findsOneWidget);
    expect(find.text('Replied'), findsOneWidget);
    await tester.tap(find.textContaining('GPS stays at zero'));
    await tester.pumpAndSettle();
    expect(find.text('Turn on precise location, then start again.'),
        findsOneWidget);
  });

  testWidgets('a closed ticket without a reply says so', (tester) async {
    await tester.pumpWidget(_app(const TicketScreen(id: 'b')));
    await tester.pumpAndSettle();
    expect(find.textContaining('closed without a written reply'),
        findsOneWidget);
  });

  testWidgets('no tickets, and a list that cannot load', (tester) async {
    await tester.pumpWidget(
        _app(const SupportScreen(), tickets: Stream.value(const [])));
    await tester.pumpAndSettle();
    expect(find.text('No tickets yet.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(const SupportScreen(),
        tickets: Stream.error(StateError('offline'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not load your tickets'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a rep reports a problem; empty text is stopped first',
      (tester) async {
    await _small(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(
        Builder(
            builder: (c) => TextButton(
                onPressed: () => reportProblem(c, category: fieldSalesCategory),
                child: const Text('go'))),
        repo: repo));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await _tapSend(tester);
    expect(repo.sent, isEmpty);
    expect(find.textContaining('at least 10 characters'), findsOneWidget);
    await tester.enterText(_subject, 'Visit is not saving');
    await tester.enterText(_description, 'It keeps loading after I press save');
    await _tapSend(tester);
    await tester.pumpAndSettle();
    expect(repo.sent, [
      (
        'Visit is not saving',
        fieldSalesCategory,
        'It keeps loading after I press save',
        'medium'
      )
    ]);
    expect(repo.installs.single, _phone);
    // Back on the list of tickets, with the form gone.
    expect(find.text('Support tickets'), findsOneWidget);
    expect(find.byType(NewTicketScreen), findsNothing);
  });

  testWidgets('a refused ticket keeps the text; a double tap sends once',
      (tester) async {
    final gate = Completer<bool>();
    final repo = _Repo(() => gate.future);
    await tester.pumpWidget(_app(const NewTicketScreen(), repo: repo));
    await tester.enterText(_subject, 'Bill is wrong');
    await tester.enterText(_description, 'The total does not match the items');
    await _tapSend(tester);
    await tester.tap(find.byType(FilledButton), warnIfMissed: false);
    await tester.pump();
    expect(repo.sent.length, 1);
    gate.completeError(StateError('denied'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Could not send the ticket'), findsOneWidget);
    expect(find.text('Bill is wrong'), findsOneWidget);
  });

  testWidgets('leaving with typed text asks first', (tester) async {
    await tester.pumpWidget(_app(Builder(
        builder: (c) => TextButton(
            onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(
                builder: (_) => const NewTicketScreen())),
            child: const Text('go')))));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.enterText(_subject, 'Half written');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard this ticket?'), findsOneWidget);
    await tester.tap(find.text('Keep writing'));
    await tester.pumpAndSettle();
    expect(find.text('Half written'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(NewTicketScreen), findsNothing);
  });
}
