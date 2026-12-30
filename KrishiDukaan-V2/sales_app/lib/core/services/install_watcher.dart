import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/data/sales_user.dart';
import '../providers/auth_provider.dart';
import 'install_info.dart';

final installInfoProvider = FutureProvider<InstallInfo?>(
  (_) => InstallInfo.read(),
);

final installReporterProvider = Provider(
  (_) => InstallReporter.firestore('kd-sales', FirebaseFirestore.instance),
);

Map<String, Object?> installPerson(SalesUser u) => {
  'userId': u.uid,
  'userName': u.displayName,
  'userEmail': u.email.toLowerCase(),
  'userPhone': indianMobile(u.phone),
  'role': u.role,
  'searchName': u.displayName.toLowerCase(),
};

/// "+919876543210" however the number was saved, so the admin can search it.
String indianMobile(String phone) {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  return digits.length < 10
      ? phone.trim()
      : '+91${digits.substring(digits.length - 10)}';
}

/// Reports the installed build once a rep is signed in, and again when the app
/// comes back to the front (it may stay open for days).
class InstallWatcher extends ConsumerStatefulWidget {
  const InstallWatcher({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<InstallWatcher> createState() => _InstallWatcherState();
}

class _InstallWatcherState extends ConsumerState<InstallWatcher>
    with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(currentSalesUserProvider, (_, next) {
      if (next != null) _soon();
    }, fireImmediately: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _soon();
  }

  /// A few seconds later, so the first screen gets the network first.
  void _soon() {
    if (kDebugMode) return; // a developer's run is not an installed build
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 4), () {
      final user = ref.read(currentSalesUserProvider);
      if (user == null) return;
      unawaited(ref.read(installReporterProvider).seen(installPerson(user)));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
