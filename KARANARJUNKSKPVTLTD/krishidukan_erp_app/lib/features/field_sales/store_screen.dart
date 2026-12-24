import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import '../../widgets/ui.dart';
import '../auth/auth_repository.dart';
import 'field_sales_models.dart';
import 'field_sales_repository.dart';
import 'field_sales_screen.dart'
    show LeadStatusChip, VisitTile, showLeadSheet, showVisitSheet;

Future<void> callPhone(String phone) =>
    launchUrl(Uri(scheme: 'tel', path: phone));

/// A shop the team is working: contact, location, notes and its recent visits.
class StoreScreen extends ConsumerWidget {
  const StoreScreen({super.key, required this.leadId, required this.repId});
  final String leadId;

  /// Whose records to read: the rep's own, or null for the whole team.
  final String? repId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final leads = ref.watch(fsLeadsProvider(repId));
    final l = leads.valueOrNull?.where((x) => x.id == leadId).firstOrNull;
    final visits = ref.watch(
      fsVisitsProvider((istDaysAgo(90), istDateKey(), repId)),
    );
    if (l == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Lead')),
        body: leads.isLoading
            ? const Center(child: CircularProgressIndicator())
            : const EmptyNote('This lead is no longer available.'),
      );
    }
    final history =
        [
          for (final v in visits.valueOrNull ?? const <SalesVisit>[])
            if (v.partyId == l.id) v,
        ]..sort(
          (a, b) => (b.visitedAt ?? DateTime.now()).compareTo(
            a.visitedAt ?? DateTime.now(),
          ),
        );
    final place = l.location;
    // Only the rep who has this shop logs visits to it.
    final me = ref.watch(appUserProvider).valueOrNull;
    final mine = me?.role == 'sales' && me?.uid == l.repId;
    final today = istDateKey();
    final open = !mine
        ? null
        : ref
              .watch(fsSessionsProvider((istDaysAgo(30), today, repId)))
              .valueOrNull
              ?.where((s) => s.isOpen && s.dateKey == today)
              .firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.name),
        actions: [
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => showLeadSheet(context, lead: l),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LeadStatusChip(l.status),
                InfoRow(
                  'Contact',
                  l.contactPerson.isEmpty ? 'Not added' : l.contactPerson,
                ),
                InfoRow('Phone', l.phone.isEmpty ? 'Not added' : l.phone),
                InfoRow('Area', l.area.isEmpty ? 'Not added' : l.area),
                InfoRow('Salesperson', l.repName),
                InfoRow(
                  'Location',
                  place == null
                      ? 'Not saved'
                      : '${place.lat.toStringAsFixed(5)}, ${place.lng.toStringAsFixed(5)}',
                ),
                if (l.notes.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    l.notes,
                    style: AppText.body.copyWith(color: AppColors.inkDim),
                  ),
                ],
                const SizedBox(height: 12),
                if (mine) ...[
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: () =>
                        showVisitSheet(context, session: open, lead: l),
                    icon: const Icon(Icons.add_location_alt_rounded, size: 18),
                    label: const Text('Log visit'),
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: l.phone.isEmpty
                            ? null
                            : () => callPhone(l.phone),
                        icon: const Icon(Icons.call_rounded, size: 18),
                        label: const Text('Call'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: place == null
                            ? null
                            : () => launchUrl(
                                mapsDirectionsUri(place),
                                mode: LaunchMode.externalApplication,
                              ),
                        icon: const Icon(Icons.directions_rounded, size: 18),
                        label: const Text('Directions'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SectionHeader('Visits in the last 90 days'),
          if (visits.hasError)
            Text(
              'Could not load visits. Check your connection.',
              style: AppText.body.copyWith(color: AppColors.critical),
            )
          else if (!visits.hasValue)
            const Center(child: CircularProgressIndicator())
          else if (history.isEmpty)
            const EmptyNote('No visits yet.', icon: Icons.storefront_outlined)
          else
            for (final v in history) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 6),
                child: Text(fmtDateKey(v.dateKey), style: kMicro),
              ),
              VisitTile(v, showRep: repId == null),
            ],
        ],
      ),
    );
  }
}
