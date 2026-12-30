import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/brand.dart';
import '../../core/install_info.dart';
import 'auth_repository.dart';

final installInfoProvider =
    FutureProvider<InstallInfo?>((_) => InstallInfo.read());

final installReporterProvider = Provider((ref) => InstallReporter.firestore(
    Brand.appId, ref.watch(firestoreProvider)));

Map<String, Object?> installPerson(AppUser u) => {
      'userId': u.uid,
      'userName': u.name,
      'userEmail': u.email.toLowerCase(),
      'role': u.role,
      'tenantId': u.tenantId,
      'businessName': u.businessName,
      'searchName': u.name.trim().toLowerCase(),
      'searchBusiness': u.businessName.trim().toLowerCase(),
    };

/// Reports the installed build once someone is signed in, and again when the
/// app comes back to the front (it may stay open for days).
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
    ref.listenManual(appUserProvider, (_, next) {
      if (next.valueOrNull != null) _soon();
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
      final user = ref.read(appUserProvider).valueOrNull;
      if (user == null || user.tenantId.isEmpty) return;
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
