import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/install_info.dart';
import '../auth/auth_repository.dart';
import 'support_models.dart';

/// Tickets the signed-in person raised. firestore.rules allow nobody else's, so
/// both filters are required; being equality filters they need no index.
class SupportRepository {
  SupportRepository(this._db, this._user);

  final FirebaseFirestore _db;
  final AppUser _user;

  Stream<List<SupportTicket>> watchMine() => _db
      .collection(ticketsCollection)
      .where('tenantId', isEqualTo: _user.tenantId)
      .where('userId', isEqualTo: _user.uid)
      .snapshots(includeMetadataChanges: true)
      .map((s) => [
            for (final d in s.docs)
              SupportTicket.fromDoc(d.id, d.data(),
                  pending: d.metadata.hasPendingWrites)
          ]..sort(newestFirst));

  /// True once the server has it. False when there is no connection yet: the
  /// ticket is kept on the phone and goes out by itself. A refusal throws.
  Future<bool> create({
    required String subject,
    required String category,
    required String description,
    required String priority,
    InstallInfo? install,
  }) =>
      _db
          .collection(ticketsCollection)
          .add(newTicketDoc(
            subject: subject,
            category: category,
            description: description,
            priority: priority,
            tenantId: _user.tenantId,
            businessName: _user.businessName,
            userId: _user.uid,
            userName: _user.name,
            userEmail: _user.email,
            userRole: _user.role,
            install: install,
          ))
          .then((_) => true)
          .timeout(const Duration(seconds: 10), onTimeout: () => false);
}

final supportRepositoryProvider = Provider<SupportRepository?>((ref) {
  final user = ref.watch(appUserProvider).valueOrNull;
  if (user == null || user.tenantId.isEmpty) return null;
  return SupportRepository(ref.watch(firestoreProvider), user);
});

final myTicketsProvider = StreamProvider.autoDispose<List<SupportTicket>>(
    (ref) =>
        ref.watch(supportRepositoryProvider)?.watchMine() ??
        const Stream.empty());
