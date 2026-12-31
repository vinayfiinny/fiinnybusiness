import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/user_model.dart';
import 'install_info.dart';

final installInfoProvider = FutureProvider<InstallInfo?>(
  (_) => InstallInfo.read(),
);

/// "+919876543210" however the number was saved, so the admin can search it.
String indianMobile(String phone) {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  return digits.length < 10
      ? phone.trim()
      : '+91${digits.substring(digits.length - 10)}';
}

Map<String, Object?> installPerson(String uid, UserModel user) {
  final name = user.name.trim();
  return {
    'userId': uid,
    'userName': name,
    'userEmail': (user.email ?? '').trim().toLowerCase(),
    'userPhone': indianMobile(user.phone),
    'role': user.role,
    'searchName': name.toLowerCase(),
  };
}

/// Reports the installed build of whoever is signed in. See install_info.dart.
class InstallTracker {
  InstallTracker._();

  static final _reporter = InstallReporter.firestore(
    defaultTargetPlatform == TargetPlatform.iOS ? 'kd-ios' : 'kd-android',
    FirebaseFirestore.instance,
  );
  static UserModel? _user;
  static Timer? _timer;

  /// The signed-in person changed, or their profile did.
  static void userChanged(UserModel? user) {
    _user = user;
    if (user != null) _soon();
  }

  /// The app came back to the front; it may stay open for days.
  static void resumed() {
    if (_user != null) _soon();
  }

  /// Some seconds later, so the first screen gets the network first.
  static void _soon() {
    // A developer's run is not an installed build.
    if (kIsWeb || kDebugMode) return;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 6), () {
      final user = _user;
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (user == null || uid == null) return;
      unawaited(_reporter.seen(installPerson(uid, user)));
    });
  }

  /// Marks this phone as signed out, then signs out.
  static Future<void> signOut() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    _timer?.cancel();
    if (uid != null && !kIsWeb) await _reporter.signedOut(uid);
    await FirebaseAuth.instance.signOut();
  }
}
