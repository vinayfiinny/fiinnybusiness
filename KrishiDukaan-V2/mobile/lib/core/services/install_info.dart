import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which build of the app this phone runs, and the record that tells support.
///
/// One small document per person per phone, appInstalls/{uid}_{installId},
/// written at most once a day, and again when the app is updated or someone
/// else signs in. It must never slow down or break the app: every failure is
/// swallowed and tried again the next time the app opens.
///
/// The ERP and sales apps have the same file; here iPhones report too.
/// firestore.rules (validAppInstall) checks the shape.

const appInstallsCollection = 'appInstalls';

const _channel = MethodChannel('app_install');

/// The code the build was made from, set by GitHub Actions.
const _commit = String.fromEnvironment('GIT_SHA');

class InstallInfo {
  const InstallInfo({
    required this.installId,
    required this.version,
    required this.build,
    required this.device,
    required this.os,
    this.commit = _commit,
  });

  final String installId;
  final String version;
  final int build;
  final String device;
  final String os;
  final String commit;

  /// "2.1.4 (142)"
  String get label => '$version ($build)';

  /// What to send to support, on two lines.
  String describe(String appName) =>
      '$appName $label${commit.isEmpty ? '' : ' · $commit'}\n$device · $os';

  Map<String, Object?> toMap() => {
        'version': version,
        'build': build,
        'commit': commit,
        'device': _clip(device, 80),
        'os': _clip(os, 40),
      };

  /// Null where the app has no installed build to report (web).
  static Future<InstallInfo?> read() async {
    if (kIsWeb) return null;
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('read');
      final id = m?['installId'], version = m?['version'], build = m?['build'];
      if (id is! String || version is! String || build is! int) return null;
      return InstallInfo(
        installId: id,
        version: version,
        build: build,
        device: '${m?['device'] ?? ''}',
        os: '${m?['os'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }
}

String _clip(String s, int max) => s.length <= max ? s : s.substring(0, max);

/// Sorts builds of one app from old to new as plain text, so 2.10 comes after
/// 2.9: "erp-karanarjun|0002.0010.0000|0000000142".
String releaseKey(String app, String version, int build) {
  final parts = version.split(RegExp(r'[+-]')).first.split('.');
  final numbers = [
    for (var i = 0; i < 3; i++)
      (i < parts.length ? int.tryParse(parts[i]) ?? 0 : 0)
          .clamp(0, 9999)
          .toString()
          .padLeft(4, '0')
  ];
  return '$app|${numbers.join('.')}|${build.toString().padLeft(10, '0')}';
}

typedef InstallWrite = Future<void> Function(
    String docId, Map<String, Object?> data);

class InstallReporter {
  InstallReporter({
    required this.app,
    required InstallWrite save,
    required InstallWrite update,
    Future<InstallInfo?> Function() info = InstallInfo.read,
    Future<String?> Function(String uid) mark = _readMark,
    Future<void> Function(String uid, String value) setMark = _writeMark,
    DateTime Function() now = DateTime.now,
  })  : _save = save,
        _update = update,
        _info = info,
        _mark = mark,
        _setMark = setMark,
        _now = now;

  /// Writes to [db], where firestore.rules let people write only their own.
  factory InstallReporter.firestore(String app, FirebaseFirestore db) {
    DocumentReference<Map<String, dynamic>> doc(String id) =>
        db.collection(appInstallsCollection).doc(id);
    return InstallReporter(
      app: app,
      save: (id, data) => doc(id).set(data, SetOptions(merge: true)),
      update: (id, data) => doc(id).update(data),
    );
  }

  /// "kd-android" or "kd-ios": the two stores have their own version numbers.
  final String app;
  final InstallWrite _save;
  final InstallWrite _update;
  final Future<InstallInfo?> Function() _info;
  final Future<String?> Function(String uid) _mark;
  final Future<void> Function(String uid, String value) _setMark;
  final DateTime Function() _now;

  /// What this run of the app has already handed to Firestore. Offline, the
  /// write waits on the phone; without this every reopen would queue another.
  String? _sent;
  bool _busy = false;

  /// Just after a sign-out, so a report already on its way cannot undo it.
  DateTime? _quietUntil;

  /// A phone backup may carry these to a new phone. That is harmless: the text
  /// holds the install id, which is never carried over.
  static Future<String?> _readMark(String uid) async =>
      (await SharedPreferences.getInstance()).getString('app_install_$uid');
  static Future<void> _writeMark(String uid, String value) async {
    await (await SharedPreferences.getInstance())
        .setString('app_install_$uid', value);
  }

  /// Records that [person] (their userId, name, role and so on) has the app
  /// open on this phone. Cheap to call often: it writes only when something
  /// changed or a new day began.
  Future<void> seen(Map<String, Object?> person) async {
    if (_busy || (_quietUntil?.isAfter(_now()) ?? false)) return;
    _busy = true;
    try {
      final info = await _info();
      final uid = '${person['userId'] ?? ''}';
      if (info == null || uid.isEmpty) return;
      final day = _now()
          .toUtc()
          .add(const Duration(hours: 5, minutes: 30))
          .toIso8601String()
          .substring(0, 10);
      final state = [day, info.installId, info.toMap(), person].join('|');
      if (state == _sent) return;
      final before = await _mark(uid);
      if (state == before) {
        _sent = state;
        return;
      }
      _sent = state;
      await _save('${uid}_${info.installId}', {
        for (final e in person.entries)
          e.key: e.value is String ? _clip(e.value! as String, 120) : e.value,
        ...info.toMap(),
        'installId': info.installId,
        'app': app,
        'release': releaseKey(app, info.version, info.build),
        'lastSeenAt': FieldValue.serverTimestamp(),
        'signedOutAt': null,
        'expireAt': _expiry(),
        if (before == null) 'firstSeenAt': FieldValue.serverTimestamp(),
      });
      await _setMark(uid, state);
    } catch (_) {
      // Refused or failed: try again the next time the app is opened.
      _sent = null;
    } finally {
      _busy = false;
    }
  }

  /// Marks this phone as signed out. Call before signing out, while the person
  /// may still write. Waits only briefly, so signing out offline is not slow.
  Future<void> signedOut(String uid) async {
    _sent = null;
    _quietUntil = _now().add(const Duration(seconds: 5));
    try {
      final info = await _info();
      if (info == null || await _mark(uid) == null) return;
      // Forget today's record first, so signing in again writes a new one. Not
      // to null: that would make this phone look new.
      await _setMark(uid, 'signed out');
      await _update('${uid}_${info.installId}', {
        'signedOutAt': FieldValue.serverTimestamp(),
        'lastSeenAt': FieldValue.serverTimestamp(),
        'expireAt': _expiry(),
      }).timeout(const Duration(milliseconds: 1500));
    } catch (_) {
      // Signing out goes ahead; the record goes quiet by itself.
    }
  }

  /// Records nobody has touched for 180 days are deleted by Firestore.
  Timestamp _expiry() =>
      Timestamp.fromDate(_now().add(const Duration(days: 180)));
}
