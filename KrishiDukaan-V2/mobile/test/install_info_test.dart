import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishidukaan_app/core/services/install_info.dart';
import 'package:krishidukaan_app/core/services/install_tracker.dart';

InstallInfo _phone(
        {String id = '0f8fad5b-d9cb-469f-a165-70867728950e',
        String version = '2.1.4',
        int build = 142,
        String os = 'Android 13'}) =>
    InstallInfo(
        installId: id,
        version: version,
        build: build,
        device: 'Samsung SM-A125F',
        os: os,
        commit: 'a1b2c3d4');

class _Fake {
  InstallInfo? phone = _phone();
  DateTime now = DateTime.utc(2026, 12, 30, 12);
  final marks = <String, String>{};
  final writes = <(String, Map<String, Object?>)>[];
  Future<void> Function()? answer;

  late final reporter = InstallReporter(
    app: 'kd-android',
    save: _write,
    update: _write,
    info: () async => phone,
    mark: (uid) async => marks[uid],
    setMark: (uid, v) async => marks[uid] = v,
    now: () => now,
  );

  /// The app opened again: nothing remembered but what is on the phone.
  _Fake reopened() => _Fake()
    ..phone = phone
    ..now = now
    ..marks.addAll(marks);

  Future<void> _write(String id, Map<String, Object?> data) {
    writes.add((id, data));
    return answer?.call() ?? Future.value();
  }
}

Map<String, Object?> _person([String uid = 'u1', String role = 'sales']) =>
    {'userId': uid, 'userName': 'Suresh', 'role': role};

void main() {
  test('phones are saved one way for searching', () {
    for (final p in ['9876543210', '+91 98765 43210', '09876543210']) {
      expect(indianMobile(p), '+919876543210', reason: p);
    }
    expect(indianMobile(''), '');
    expect(indianMobile(' 123 '), '123');
  });

  test('release sorts versions as numbers, whatever their length', () {
    final got = [
      releaseKey('erp', '2.10.0', 3),
      releaseKey('erp', '2.9.1', 900),
      releaseKey('erp', '2.9.1', 1000),
      releaseKey('erp', '2.9', 5),
      releaseKey('erp', '2.9.1-uat+4', 7),
    ]..sort();
    expect(got, [
      'erp|0002.0009.0000|0000000005',
      'erp|0002.0009.0001|0000000007',
      'erp|0002.0009.0001|0000000900',
      'erp|0002.0009.0001|0000001000',
      'erp|0002.0010.0000|0000000003',
    ]);
    expect(releaseKey('erp', 'odd', 1), 'erp|0000.0000.0000|0000000001');
  });

  test('one write a day, however often the app is opened', () async {
    var f = _Fake();
    await f.reporter.seen(_person());
    await f.reporter.seen(_person());
    expect(f.writes, hasLength(1));
    final (id, d) = f.writes.single;
    expect(id, 'u1_0f8fad5b-d9cb-469f-a165-70867728950e');
    expect(d['release'], 'kd-android|0002.0001.0004|0000000142');
    expect((d['version'], d['build'], d['commit']), ('2.1.4', 142, 'a1b2c3d4'));
    expect(d.containsKey('firstSeenAt'), isTrue);
    expect(d['signedOutAt'], isNull);
    f = f.reopened();
    await f.reporter.seen(_person());
    expect(f.writes, isEmpty);
    // 00:10 on 31 Dec in India is still the 30th in UTC.
    f.now = DateTime.utc(2026, 12, 30, 18, 40);
    await f.reporter.seen(_person());
    expect(f.writes, hasLength(1));
    expect(f.writes.single.$2.containsKey('firstSeenAt'), isFalse);
  });

  test('an update, new Android or new role is written the same day', () async {
    var f = _Fake();
    await f.reporter.seen(_person());
    for (final change in <void Function(_Fake)>[
      (f) => f.phone = _phone(build: 143),
      (f) => f.phone = _phone(build: 143, os: 'Android 14'),
    ]) {
      f = f.reopened();
      change(f);
      await f.reporter.seen(_person());
      expect(f.writes, hasLength(1));
    }
    f = f.reopened();
    await f.reporter.seen(_person('u1', 'admin'));
    expect(f.writes, hasLength(1));
  });

  test('two people on one phone, one person on two phones: separate records',
      () async {
    final f = _Fake();
    await f.reporter.seen(_person('u1'));
    await f.reporter.seen(_person('u2'));
    final other = _Fake()
      ..phone = _phone(id: '11111111-1111-4111-8111-111111111111');
    await other.reporter.seen(_person('u1'));
    expect({...f.writes, ...other.writes}.map((w) => w.$1).toSet(),
        hasLength(3));
  });

  test('a backup restored on a new phone still writes', () async {
    final old = _Fake();
    await old.reporter.seen(_person());
    final fresh = old.reopened()
      ..phone = _phone(id: '11111111-1111-4111-8111-111111111111');
    await fresh.reporter.seen(_person());
    expect(fresh.writes, hasLength(1));
  });

  test('offline: one write waits, reopening does not queue more', () async {
    final f = _Fake();
    final online = Completer<void>();
    f.answer = () => online.future;
    unawaited(f.reporter.seen(_person()));
    await pumpEventQueue();
    await f.reporter.seen(_person());
    expect(f.writes, hasLength(1));
    expect(f.marks, isEmpty, reason: 'not done until the server has it');
    online.complete();
    await pumpEventQueue();
    expect(f.marks, hasLength(1));
  });

  test('a refused write is tried again and never throws', () async {
    final f = _Fake()..answer = () => Future.error(StateError('denied'));
    await f.reporter.seen(_person());
    f.answer = null;
    await f.reporter.seen(_person());
    expect(f.writes, hasLength(2));
    expect(f.marks, hasLength(1));
  });

  test('no phone details or no user: nothing is written', () async {
    final f = _Fake()..phone = null;
    await f.reporter.seen(_person());
    await f.reporter.signedOut('u1');
    f.phone = _phone();
    await f.reporter.seen(_person(''));
    expect(f.writes, isEmpty);
  });

  test('signing out marks the phone; signing in again the same day clears it',
      () async {
    final f = _Fake();
    await f.reporter.seen(_person());
    await f.reporter.signedOut('u1');
    expect(f.writes.last.$2['signedOutAt'], isA<FieldValue>());
    // A report already on its way does not undo it.
    await f.reporter.seen(_person());
    expect(f.writes, hasLength(2));
    f.now = f.now.add(const Duration(seconds: 10));
    await f.reporter.seen(_person());
    expect(f.writes, hasLength(3));
    expect(f.writes.last.$2['signedOutAt'], isNull);
    expect(f.writes.last.$2.containsKey('firstSeenAt'), isFalse);
  });

  test('signing out offline is not held up', () async {
    final f = _Fake();
    await f.reporter.seen(_person());
    f.answer = () => Completer<void>().future;
    await f.reporter.signedOut('u1').timeout(const Duration(seconds: 3));
  });

  test('someone never recorded here signs out without a write', () async {
    final f = _Fake();
    await f.reporter.signedOut('u9');
    expect(f.writes, isEmpty);
  });

  test('the record expires after 180 days and long names are cut', () async {
    final f = _Fake();
    await f.reporter.seen({..._person(), 'userName': 'x' * 500});
    final d = f.writes.single.$2;
    expect((d['userName']! as String).length, 120);
    expect((d['expireAt']! as Timestamp).toDate().difference(f.now).inDays, 180);
  });
}
