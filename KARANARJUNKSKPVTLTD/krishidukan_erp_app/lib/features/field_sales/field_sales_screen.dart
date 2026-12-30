import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../widgets/form_bits.dart';
import '../../widgets/ui.dart';
import '../auth/auth_repository.dart';
import '../customers/customer.dart';
import '../customers/customers_repository.dart';
import '../support/support_models.dart';
import '../support/support_screen.dart';
import 'day_sessions.dart';
import 'field_sales_models.dart';
import 'field_sales_repository.dart';
import 'location_field.dart';
import 'location_service.dart';
import 'month_bar.dart';
import 'reports_tab.dart';
import 'sales_input.dart';
import 'store_screen.dart';
import 'targets_tab.dart';

/// The sales rep's workspace — same features and data as the web's
/// /field-sales: start/end the day with GPS, log visits, leads, attendance,
/// expense claims, daily sessions, targets and
/// reports. Every read is the rep's own records.
class FieldSalesScreen extends ConsumerStatefulWidget {
  const FieldSalesScreen({super.key});

  @override
  ConsumerState<FieldSalesScreen> createState() => _FieldSalesScreenState();
}

class _FieldSalesScreenState extends ConsumerState<FieldSalesScreen> {
  StreamSubscription<GeoFix>? _tracker;
  String? _trackingSession;
  bool _busy = false;

  @override
  void dispose() {
    _tracker?.cancel();
    super.dispose();
  }

  /// Best-effort route points as the rep moves, while the day is open and the
  /// app is running.
  void _syncTracker(DaySession? open, FieldSalesRepository? repo) {
    final id = repo == null ? null : open?.id;
    if (id == _trackingSession) return;
    _tracker?.cancel();
    _tracker = null;
    _trackingSession = id;
    if (id == null) return;
    // If GPS is switched off the stream ends; the next rebuild starts it again.
    void stopped() => _trackingSession = null;
    _tracker = ref.read(locationServiceProvider).track().listen(
        (fix) => repo!.addTrackPoint(id, fix).catchError((_) {}),
        onError: (_) => stopped(),
        onDone: stopped,
        cancelOnError: true);
  }

  Future<void> _run(Future<void> Function() task) async {
    setState(() => _busy = true);
    try {
      await task();
    } catch (e) {
      if (mounted) {
        showError(
            context, 'Could not save. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(appUserProvider).valueOrNull;
    final uid = user?.uid;
    final today = istDateKey();
    final range = (istDaysAgo(30), today, uid);
    final sessions = ref.watch(fsSessionsProvider(range));
    final visits = ref.watch(fsVisitsProvider(range));
    final leads = ref.watch(fsLeadsProvider(uid));
    final marked = ref.watch(fsAttendanceProvider((today, today, uid)));
    final target =
        ref.watch(fsTargetsProvider(today.substring(0, 7))).valueOrNull?[uid];

    // Latest first: a rep may start and end more than one session on the same date.
    // A just-started session has no server time yet, so it counts as newest.
    int startMs(DaySession s) => s.startedAt?.millisecondsSinceEpoch ?? 1 << 62;
    final todaySessions = (sessions.valueOrNull ?? const <DaySession>[])
        .where((s) => s.dateKey == today)
        .toList()
      ..sort((a, b) => startMs(b).compareTo(startMs(a)));
    final open = todaySessions.where((s) => s.isOpen).firstOrNull;
    final closed = todaySessions.where((s) => !s.isOpen).firstOrNull;
    final forgotten = (sessions.valueOrNull ?? const <DaySession>[])
        .where((s) => s.isOpen && s.dateKey.compareTo(today) < 0)
        .toList();
    final allVisits = visits.valueOrNull ?? const <SalesVisit>[];
    final todayVisits = allVisits.where((v) => v.dateKey == today).toList()
      ..sort((a, b) => (b.visitedAt ?? DateTime.now())
          .compareTo(a.visitedAt ?? DateTime.now()));
    final repo = ref.watch(fieldSalesRepositoryProvider);
    _syncTracker(open, repo);

    final error = sessions.error ?? visits.error ?? leads.error;

    return DefaultTabController(
      length: 7,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Row(children: [
                Expanded(
                  child: Text('Field Sales', style: AppText.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 8),
                Text(fmtDateKey(today), style: AppText.label),
                IconButton(
                  tooltip: 'Report a problem',
                  icon: const Icon(Icons.support_agent_rounded),
                  onPressed: () =>
                      reportProblem(context, category: fieldSalesCategory),
                ),
              ]),
            ),
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: const [
                Tab(text: 'Today'),
                Tab(text: 'Daily sessions'),
                Tab(text: 'Targets'),
                Tab(text: 'Leads'),
                Tab(text: 'Attendance'),
                Tab(text: 'Expenses'),
                Tab(text: 'Reports'),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                    'Could not load sales data. You may not have access, or you are offline.',
                    style: AppText.body.copyWith(color: AppColors.critical)),
              ),
            Expanded(
              child: TabBarView(children: [
                _TodayTab(
                  open: open,
                  closed: closed,
                  forgotten: forgotten,
                  onCloseForgotten: repo == null || !visits.hasValue
                      ? null
                      : (s) => _run(() async {
                            await repo.closeForgottenDay(s, allVisits);
                            if (context.mounted) {
                              showInfo(
                                  context, '${fmtDateKey(s.dateKey)} closed.');
                            }
                          }),
                  todayVisits: todayVisits,
                  activeLeads: (leads.valueOrNull ?? const [])
                      .where((l) => l.isOpen)
                      .length,
                  busy: _busy,
                  target: target,
                  closedKm: closed?.distance(allVisits),
                  // Not until both have loaded, or a second session could open.
                  onStart: repo == null || !sessions.hasValue || !marked.hasValue
                      ? null
                      : () => _run(() async {
                            // No location, no session.
                            final place = await locate(
                                context, ref.read(locationServiceProvider),
                                title: 'Day not started');
                            if (place.fix == null) return;
                            await repo.startDay(place.fix!,
                                marked: marked.value?.firstOrNull?.status);
                            if (context.mounted) {
                              showInfo(
                                  context, 'Day started. Location recorded.');
                            }
                          }),
                  onEnd: repo == null || open == null
                      ? null
                      : () async {
                          final ok = await _confirm(
                              context, 'End your working day now?');
                          if (!ok) return;
                          await _run(() async {
                            final fix = (await ref
                                    .read(locationServiceProvider)
                                    .acquire())
                                .fix;
                            final km = await repo.endDay(open, allVisits, fix);
                            if (context.mounted) {
                              showInfo(context, 'Day ended · $km km travelled');
                            }
                          });
                        },
                  onLogVisit: () => showVisitSheet(context, session: open),
                ),
                DaySessionList(
                    range: range,
                    sessions: sessions.valueOrNull ?? const [],
                    visits: allVisits),
                RepTargetsTab(uid: uid),
                _LeadsTab(
                    uid: uid,
                    leads: leads.valueOrNull ?? const [], session: open),
                _AttendanceTab(uid: uid, name: user?.name ?? ''),
                _ExpensesTab(uid: uid),
                ReportsTab(uid: uid),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

}

/// Log a visit; with [lead], to that shop.
Future<void> showVisitSheet(BuildContext context,
        {required DaySession? session, SalesLead? lead}) =>
    showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _VisitSheet(session: session, lead: lead));

Future<bool> _confirm(BuildContext context, String message) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Yes')),
        ],
      ),
    ) ==
    true;

double? _amount(String s) {
  final v = double.tryParse(s.replaceAll(',', '').trim());
  return v != null && v > 0 ? (v * 100).round() / 100 : null;
}

double _sum(Iterable<double?> xs) => xs.fold(0, (a, x) => a + (x ?? 0));

// ── Today ───────────────────────────────────────────────────────────────────
class _TodayTab extends StatelessWidget {
  const _TodayTab({
    required this.open,
    required this.closed,
    required this.forgotten,
    required this.onCloseForgotten,
    required this.todayVisits,
    required this.activeLeads,
    required this.busy,
    required this.onStart,
    required this.onEnd,
    required this.onLogVisit,
    required this.target,
    required this.closedKm,
  });

  final DaySession? open;
  final DaySession? closed;
  final List<DaySession> forgotten;
  final void Function(DaySession)? onCloseForgotten;
  final List<SalesVisit> todayVisits;
  final int activeLeads;
  final bool busy;
  final VoidCallback? onStart;
  final VoidCallback? onEnd;
  final VoidCallback onLogVisit;
  final SalesTarget? target;
  final double? closedKm;

  @override
  Widget build(BuildContext context) {
    final status = open != null
        ? 'Day in progress since ${fmtIstTime(open!.startedAt)}'
        : closed != null
            ? 'Day closed · ${fmtIstTime(closed!.startedAt)} – ${fmtIstTime(closed!.endedAt)} · ${closedKm ?? 0} km'
            : 'Day not started yet';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
      children: [
        for (final s in forgotten) ...[
          AppCard(
            child: Row(children: [
              Expanded(
                child: Text('Your day on ${fmtDateKey(s.dateKey)} was not ended.',
                    style: AppText.body),
              ),
              TextButton(
                onPressed: busy || onCloseForgotten == null
                    ? null
                    : () => onCloseForgotten!(s),
                child: const Text('Close that day'),
              ),
            ]),
          ),
          const SizedBox(height: 12),
        ],
        AppCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (open != null) ...[
                StatusChip('Live', color: AppColors.good),
                const SizedBox(width: 8),
              ],
              Expanded(child: Text(status, style: AppText.section)),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: open == null
                    ? BusyButton(
                        label: 'Start day',
                        icon: Icons.play_arrow_rounded,
                        busy: busy,
                        onPressed: onStart)
                    : FilledButton.icon(
                        onPressed: onLogVisit,
                        icon: const Icon(Icons.add_location_alt_rounded),
                        label: const Text('Log visit')),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: open == null
                    ? OutlinedButton.icon(
                        onPressed: onLogVisit,
                        icon: const Icon(Icons.add_location_alt_outlined),
                        label: const Text('Log visit'))
                    : OutlinedButton.icon(
                        onPressed: busy ? null : onEnd,
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text('End day')),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        // Rows of Expanded (not a fixed-ratio grid) so the tiles grow with
        // large system font sizes instead of clipping.
        Row(children: [
          Expanded(child: _Kpi('Visits today', '${todayVisits.length}')),
          const SizedBox(width: 10),
          Expanded(
              child: _Kpi('Orders today',
                  fmtInrCompact(_sum(todayVisits.map((v) => v.orderValue))))),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: _Kpi(
                  'Collected today',
                  fmtInrCompact(
                      _sum(todayVisits.map((v) => v.collectedAmount))))),
          const SizedBox(width: 10),
          Expanded(child: _Kpi('Active leads', '$activeLeads')),
        ]),
        if (target != null) ...[
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: _Kpi('Invoice target', targetText(target!.invoice),
                    onTap: () =>
                        DefaultTabController.of(context).animateTo(2))),
            const SizedBox(width: 10),
            Expanded(
                child: _Kpi('Payment target', targetText(target!.payment),
                    onTap: () =>
                        DefaultTabController.of(context).animateTo(2))),
          ]),
          if (target!.carried)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text("Last month's target, until a new one is set.",
                  style: AppText.label),
            ),
        ],
        const SizedBox(height: 16),
        const SectionHeader("Today's visits"),
        const SizedBox(height: 8),
        if (todayVisits.isEmpty)
          const EmptyNote('No visits logged today.',
              icon: Icons.storefront_outlined)
        else
          for (final v in todayVisits) VisitTile(v),
      ],
    );
  }
}

String targetText(double v) => v > 0 ? fmtInrCompact(v) : 'Not set';

class _Kpi extends StatelessWidget {
  const _Kpi(this.label, this.value, {this.onTap});
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => AppCard(
        onTap: onTap,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(value, style: AppText.title),
              const SizedBox(height: 2),
              Text(label, style: AppText.label),
            ]),
      );
}

/// One visit row — also used by the manager's Sales Team screen.
class VisitTile extends StatelessWidget {
  const VisitTile(this.v, {super.key, this.showRep = false, this.number});
  final SalesVisit v;
  final bool showRep;

  /// Its place in the session's route, matching the map pin.
  final int? number;

  @override
  Widget build(BuildContext context) {
    final meta = [
      if (showRep) v.repName,
      if (v.partyArea.isNotEmpty) v.partyArea,
      visitPurposes[v.purpose] ?? v.purpose,
      if (v.leadStatus != null) leadStatuses[v.leadStatus] ?? v.leadStatus!,
      if ((v.orderValue ?? 0) > 0) 'Order ${fmtInr(v.orderValue!)}',
      if ((v.collectedAmount ?? 0) > 0)
        'Collected ${fmtInr(v.collectedAmount!)}',
      if (v.location == null) 'No GPS',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 48,
              child: Text(
                  [if (number != null) '$number.', fmtIstTime(v.visitedAt)]
                      .join('\n'),
                  style: AppText.label)),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                    child: Text(v.partyName,
                        style: AppText.body
                            .copyWith(fontWeight: FontWeight.w700))),
                const SizedBox(width: 6),
                StatusChip(v.isLead ? 'Lead' : 'Customer',
                    color: v.isLead ? AppColors.warning : AppColors.primary,
                    dot: false),
              ]),
              const SizedBox(height: 3),
              Text(meta, style: AppText.label),
              if (v.notes.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(v.notes,
                    style: AppText.body.copyWith(color: AppColors.inkDim)),
              ],
              if (v.followUpDate != null) ...[
                const SizedBox(height: 4),
                Text('Follow up on ${fmtDateKey(v.followUpDate!)}',
                    style: AppText.label),
              ],
            ]),
          ),
          if (v.location != null)
            IconButton(
              tooltip: 'View on map',
              icon: const Icon(Icons.place_outlined),
              onPressed: () => launchUrl(mapsPlaceUri(v.location!),
                  mode: LaunchMode.externalApplication),
            ),
        ]),
      ),
    );
  }
}

/// Who or what a visit was to. A store is a shop not in the system yet; it is
/// saved as a lead together with the visit.
enum _Party { customer, lead, store }

// ── Visit sheet ─────────────────────────────────────────────────────────────
class _VisitSheet extends ConsumerStatefulWidget {
  const _VisitSheet({required this.session, this.lead});
  final DaySession? session;
  final SalesLead? lead;

  @override
  ConsumerState<_VisitSheet> createState() => _VisitSheetState();
}

class _VisitSheetState extends ConsumerState<_VisitSheet> {
  late _Party _party = widget.lead == null ? _Party.customer : _Party.lead;
  bool get _lead => _party != _Party.customer;
  final _storeFields = _StoreFields();
  GeoFix? _fix;
  late String? _partyId = widget.lead?.id;
  late String _q = widget.lead?.name ?? '';
  String _purpose = 'follow_up';
  late String _leadStatus = widget.lead?.status ?? 'interested';
  final _order = TextEditingController();
  final _collected = TextEditingController();
  final _notes = TextEditingController();
  String? _followUp;
  bool _saving = false;

  @override
  void dispose() {
    _storeFields.dispose();
    _order.dispose();
    _collected.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(appUserProvider).valueOrNull?.uid;
    final customers =
        ref.watch(customersProvider).valueOrNull ?? const <Customer>[];
    final leads =
        (ref.watch(fsLeadsProvider(uid)).valueOrNull ?? const <SalesLead>[])
            .where((l) => l.active);
    final options = _lead
        ? [for (final l in leads) (l.id, l.name, l.area)]
        : [for (final c in customers) (c.id, c.name, c.district)];
    final q = _q.trim().toLowerCase();
    final filtered = options
        .where((o) =>
            q.isEmpty ||
            o.$2.toLowerCase().contains(q) ||
            o.$3.toLowerCase().contains(q))
        .take(50)
        .toList();
    final selected = options.where((o) => o.$1 == _partyId).firstOrNull;
    final ready = _party == _Party.store
        ? _storeFields.ok
        : selected != null;
    final amountsOk = isAmountOk(_order.text, maxVisitAmount) &&
        isAmountOk(_collected.text, maxVisitAmount);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(children: [
            Text('Log visit', style: AppText.title),
            const Spacer(),
            IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close'),
          ]),
          if (widget.session == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                  'Your day is not started, so this visit will not be part of a day route.',
                  style: AppText.label),
            ),
          SegmentedButton<_Party>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _Party.customer, label: Text('Customer')),
              ButtonSegment(value: _Party.lead, label: Text('Lead')),
              ButtonSegment(value: _Party.store, label: Text('New store')),
            ],
            selected: {_party},
            onSelectionChanged: (s) => setState(() {
              _party = s.first;
              _partyId = null;
              _q = '';
            }),
          ),
          if (_party == _Party.store)
            ..._storeFields.build(() => setState(() {}))
          else ...[
          const SizedBox(height: 10),
          TextFormField(
            key: ValueKey(_party), // a new list starts with an empty search
            initialValue: _q,
            decoration: const InputDecoration(
                hintText: 'Search name or area',
                prefixIcon: Icon(Icons.search),
                isDense: true),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          Container(
            constraints: const BoxConstraints(maxHeight: 220),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(12),
            ),
            child: filtered.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                        _lead
                            ? 'No leads yet. Add one in the Leads tab.'
                            : 'No customers assigned to you. Ask your admin to assign retailers or districts.',
                        style: AppText.label),
                  )
                : ListView(shrinkWrap: true, children: [
                    for (final o in filtered)
                      ListTile(
                        dense: true,
                        selected: o.$1 == _partyId,
                        selectedTileColor: AppColors.primarySoft,
                        title: Text(o.$2),
                        subtitle: o.$3.isEmpty ? null : Text(o.$3),
                        trailing: o.$1 == _partyId
                            ? Icon(Icons.check_circle, color: AppColors.primary)
                            : null,
                        onTap: () => setState(() => _partyId = o.$1),
                      ),
                  ]),
          ),
          ],
          const SizedBox(height: 12),
          LocationField(
              fix: _fix, onChanged: (f) => setState(() => _fix = f)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _purpose,
            decoration: const InputDecoration(labelText: 'Purpose'),
            items: [
              for (final e in visitPurposes.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value))
            ],
            onChanged: (v) => setState(() => _purpose = v ?? _purpose),
          ),
          if (_lead) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _leadStatus,
              decoration: const InputDecoration(labelText: 'Lead status'),
              items: [
                for (final e in leadStatuses.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value))
              ],
              onChanged: (v) => setState(() => _leadStatus = v ?? _leadStatus),
            ),
          ],
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (i, c) in [_order, _collected].indexed) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(
                  child: AmountField(
                      controller: c,
                      label: i == 0 ? 'Order value' : 'Collected',
                      formatters: rupeeInput,
                      error: isAmountOk(c.text, maxVisitAmount)
                          ? null
                          : 'Enter an amount up to ${fmtInr(maxVisitAmount)}.',
                      onChanged: (_) => setState(() {}))),
            ],
          ]),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.event_rounded),
            label: Text(_followUp == null
                ? 'Follow-up date (optional)'
                : 'Follow up on ${fmtDateKey(_followUp!)}'),
            onPressed: () async {
              final now = DateTime.now();
              final d = await showDatePicker(
                  context: context,
                  firstDate: now,
                  lastDate: now.add(const Duration(days: 365)),
                  initialDate: now);
              if (d != null) {
                setState(() => _followUp =
                    istDateKey(DateTime(d.year, d.month, d.day, 12)));
              }
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notes,
            maxLines: 3,
            maxLength: 1000,
            decoration: const InputDecoration(labelText: 'Notes'),
          ),
          const SizedBox(height: 8),
          BusyButton(
            label: 'Save visit',
            icon: Icons.add_location_alt_rounded,
            busy: _saving,
            onPressed: ready && amountsOk ? () => _save(selected) : null,
          ),
        ],
      ),
    );
  }

  Future<void> _save((String, String, String)? party) async {
    final repo = ref.read(fieldSalesRepositoryProvider);
    if (repo == null) return;
    setState(() => _saving = true);
    try {
      final place = await locate(context, ref.read(locationServiceProvider),
          known: _fix, title: 'No location yet', canSkip: true);
      if (!place.go) return;
      final fix = place.fix;
      final store = _party == _Party.store ? _storeFields.value : null;
      final lead = _party == _Party.lead
          ? ref
              .read(fsLeadsProvider(repo.uid))
              .valueOrNull
              ?.where((l) => l.id == party?.$1)
              .firstOrNull
          : null;
      await repo.logVisit(
        session: widget.session,
        isLead: _lead,
        partyId: party?.$1,
        partyName: store?.name ?? party!.$2,
        partyArea: store?.area ?? party!.$3,
        store: store,
        placeLead: lead != null && lead.location == null,
        purpose: _purpose,
        leadStatus: _lead ? _leadStatus : null,
        orderValue: _amount(_order.text),
        collectedAmount: _amount(_collected.text),
        notes: _notes.text,
        followUpDate: _followUp,
        fix: fix,
      );
      if (!mounted) return;
      Navigator.pop(context);
      showInfo(
          context,
          fix != null
              ? 'Visit saved with location.'
              : 'Visit saved without location.');
    } catch (_) {
      if (mounted) {
        showError(
            context, 'Could not save. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

// ── Leads ───────────────────────────────────────────────────────────────────
class _LeadsTab extends ConsumerStatefulWidget {
  const _LeadsTab(
      {required this.uid, required this.leads, required this.session});
  final String? uid;
  final List<SalesLead> leads;
  final DaySession? session;

  @override
  ConsumerState<_LeadsTab> createState() => _LeadsTabState();
}

class _LeadsTabState extends ConsumerState<_LeadsTab> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(fieldSalesRepositoryProvider);
    final active = widget.leads.where((l) => l.active).toList();
    final q = _q.trim().toLowerCase();
    final shown = [
      for (final l in active)
        if (q.isEmpty ||
            [l.name, l.contactPerson, l.phone, l.area]
                .any((t) => t.toLowerCase().contains(q)))
          l
    ];
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'add-lead',
        onPressed: () => showLeadSheet(context, session: widget.session),
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('Lead'),
      ),
      body: active.isEmpty
          ? const EmptyNote('No leads yet. Add shops you are pitching to.',
              icon: Icons.person_search_outlined)
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
              children: [
                TextField(
                  decoration: const InputDecoration(
                      hintText: 'Search name, phone or area',
                      prefixIcon: Icon(Icons.search),
                      isDense: true),
                  onChanged: (v) => setState(() => _q = v),
                ),
                const SizedBox(height: 10),
                if (shown.isEmpty) const EmptyNote('No matching leads.'),
                for (final l in shown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: AppCard(
                      onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) =>
                                  StoreScreen(leadId: l.id, repId: widget.uid))),
                      child: Row(children: [
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(l.name,
                                    style: AppText.body
                                        .copyWith(fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                Text(
                                    [l.contactPerson, l.area]
                                        .where((s) => s.isNotEmpty)
                                        .join(' · '),
                                    style: AppText.label),
                                Text(
                                    l.lastVisitAt == null
                                        ? 'Not visited yet'
                                        : 'Last visit ${fmtDateKey(istDateKey(l.lastVisitAt!))}',
                                    style: AppText.label),
                              ]),
                        ),
                        if (l.phone.isNotEmpty)
                          IconButton(
                            tooltip: 'Call',
                            icon: Icon(Icons.call_rounded,
                                color: AppColors.primary),
                            onPressed: () => callPhone(l.phone),
                          ),
                        PopupMenuButton<String>(
                          tooltip: 'Lead status',
                          onSelected: (v) {
                            if (repo == null) return;
                            final change = v == '__archive'
                                ? repo.updateLead(l.id, {'active': false})
                                : repo.updateLead(l.id, {'status': v});
                            change.catchError((_) {
                              if (context.mounted) {
                                showError(context,
                                    'Could not save. Check your connection and try again.');
                              }
                            });
                          },
                          itemBuilder: (_) => [
                            for (final e in leadStatuses.entries)
                              CheckedPopupMenuItem(
                                  value: e.key,
                                  checked: e.key == l.status,
                                  child: Text(e.value)),
                            const PopupMenuDivider(),
                            const PopupMenuItem(
                                value: '__archive',
                                child: Text('Archive lead')),
                          ],
                          child: LeadStatusChip(l.status),
                        ),
                      ]),
                    ),
                  ),
              ],
            ),
    );
  }
}

class LeadStatusChip extends StatelessWidget {
  const LeadStatusChip(this.status, {super.key});
  final String status;

  @override
  Widget build(BuildContext context) =>
      StatusChip(leadStatuses[status] ?? status, color: _leadColor(status));
}

/// Add a lead, or (with [lead]) correct one.
Future<void> showLeadSheet(BuildContext context,
        {DaySession? session, SalesLead? lead}) =>
    showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _LeadSheet(session: session, lead: lead));

Color _leadColor(String s) => switch (s) {
      'won' => AppColors.good,
      'lost' || 'not_interested' => AppColors.critical,
      'negotiating' || 'interested' => AppColors.warning,
      _ => AppColors.primary,
    };

/// The details of a shop, shared by "Add lead" and a visit to a new store.
class _StoreFields {
  _StoreFields([SalesLead? l])
      : name = TextEditingController(text: l?.name),
        _contact = TextEditingController(text: l?.contactPerson),
        _phone = TextEditingController(text: l?.phone),
        _area = TextEditingController(text: l?.area);
  final TextEditingController name;
  final TextEditingController _contact;
  final TextEditingController _phone;
  final TextEditingController _area;

  NewStore get value => NewStore(
      name: name.text,
      contactPerson: _contact.text,
      phone: _phone.text,
      area: _area.text);

  bool get ok => isShopNameOk(name.text) && isMobileOk(_phone.text);

  List<Widget> build(VoidCallback onChanged) => [
        const SizedBox(height: 8),
        TextField(
            controller: name,
            maxLength: 120,
            decoration: InputDecoration(
                labelText: 'Shop / business name *',
                errorText: name.text.trim().isEmpty || isShopNameOk(name.text)
                    ? null
                    : shopNameProblem,
                errorMaxLines: 2),
            onChanged: (_) => onChanged()),
        TextField(
            controller: _contact,
            maxLength: 80,
            inputFormatters: personInput,
            decoration: const InputDecoration(labelText: 'Contact person')),
        TextField(
            controller: _phone,
            inputFormatters: mobileInput,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
                labelText: 'Phone',
                helperText: '10-digit mobile number',
                errorText: isMobileOk(_phone.text) ? null : phoneProblem,
                errorMaxLines: 2),
            onChanged: (_) => onChanged()),
        const SizedBox(height: 10),
        TextField(
            controller: _area,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Area / village')),
      ];

  void dispose() {
    for (final c in [name, _contact, _phone, _area]) {
      c.dispose();
    }
  }
}

class _LeadSheet extends ConsumerStatefulWidget {
  const _LeadSheet({this.session, this.lead});
  final DaySession? session;
  final SalesLead? lead;

  @override
  ConsumerState<_LeadSheet> createState() => _LeadSheetState();
}

class _LeadSheetState extends ConsumerState<_LeadSheet> {
  late final _store = _StoreFields(widget.lead);
  late GeoFix? _fix = widget.lead?.location;
  late final _notes = TextEditingController(text: widget.lead?.notes);
  late String _status = widget.lead?.status ?? 'new';
  bool _saving = false;

  @override
  void dispose() {
    _store.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(children: [
            Text(widget.lead == null ? 'Add lead' : 'Edit lead',
                style: AppText.title),
            const Spacer(),
            IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close'),
          ]),
          ..._store.build(() => setState(() {})),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _status,
            decoration: const InputDecoration(labelText: 'Status'),
            items: [
              for (final e in leadStatuses.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value))
            ],
            onChanged: (v) => setState(() => _status = v ?? _status),
          ),
          const SizedBox(height: 12),
          LocationField(
              fix: _fix, onChanged: (f) => setState(() => _fix = f)),
          const SizedBox(height: 12),
          TextField(
              controller: _notes,
              maxLines: 3,
              maxLength: 1000,
              decoration: const InputDecoration(labelText: 'Notes')),
          BusyButton(
            label: widget.lead == null ? 'Save lead' : 'Save changes',
            icon: Icons.person_add_alt_1_rounded,
            busy: _saving,
            onPressed: _store.ok ? _save : null,
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    final repo = ref.read(fieldSalesRepositoryProvider);
    if (repo == null) return;
    setState(() => _saving = true);
    try {
      if (widget.lead case final lead?) {
        final x = _store.value;
        await repo.updateLead(lead.id, {
          'name': x.name.trim(),
          'contactPerson': x.contactPerson.trim(),
          'phone': x.phone.trim(),
          'area': x.area.trim(),
          'status': _status,
          'notes': _notes.text.trim(),
          'location': _fix?.toMap(),
        });
        if (!mounted) return;
        Navigator.pop(context);
        showInfo(context, 'Lead updated.');
        return;
      }
      final place = await locate(context, ref.read(locationServiceProvider),
          known: _fix, title: 'No location yet', canSkip: true);
      if (!place.go) return;
      await repo.createLead(_store.value,
          status: _status,
          notes: _notes.text,
          fix: place.fix,
          session: widget.session);
      if (!mounted) return;
      Navigator.pop(context);
      showInfo(context, 'Lead added.');
    } catch (_) {
      if (mounted) {
        showError(
            context, 'Could not save. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

// ── Attendance ──────────────────────────────────────────────────────────────
/// The rep's attendance by date, any month, with that day's sessions and shops.
class _AttendanceTab extends ConsumerStatefulWidget {
  const _AttendanceTab({required this.uid, required this.name});
  final String? uid;
  final String name;

  @override
  ConsumerState<_AttendanceTab> createState() => _AttendanceTabState();
}

class _AttendanceTabState extends ConsumerState<_AttendanceTab> {
  String _month = istDateKey().substring(0, 7);

  @override
  Widget build(BuildContext context) {
    final uid = widget.uid;
    final today = istDateKey();
    final from = '$_month-01';
    final last = monthEnd(_month);
    final to = last.compareTo(today) >= 0 ? today : last;
    final range = (from, to, uid);
    final attendance = ref.watch(fsAttendanceProvider(range));
    final sessions = ref.watch(fsSessionsProvider(range));
    final visits = ref.watch(fsVisitsProvider(range));
    final rows = attendance.valueOrNull ?? const <SalesAttendance>[];
    final byDay = {for (final r in rows) r.dateKey: r};
    final repo = ref.watch(fieldSalesRepositoryProvider);
    int count(String s) => rows.where((r) => r.status == s).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
      children: [
        MonthBar(
            month: _month, onChanged: (m) => setState(() => _month = m)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: _Kpi('Present', '${count('present')}')),
          const SizedBox(width: 10),
          Expanded(child: _Kpi('Half day', '${count('half_day')}')),
          const SizedBox(width: 10),
          Expanded(child: _Kpi('Leave', '${count('leave')}')),
        ]),
        const SizedBox(height: 12),
        Text(
            'Starting your day marks you present. You can correct any date here later.',
            style: AppText.label),
        const SizedBox(height: 8),
        if (attendance.hasError || sessions.hasError || visits.hasError)
          Text('Could not load attendance. Check your connection.',
              style: AppText.body.copyWith(color: AppColors.critical))
        else if (!attendance.hasValue)
          const Center(child: CircularProgressIndicator())
        else
          for (final d in dateKeysBetween(from, to).reversed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AttendanceDay(
                title: fmtDateKey(d),
                status: byDay[d]?.status,
                range: range,
                sessions: [
                  for (final s in sessions.valueOrNull ?? const <DaySession>[])
                    if (s.dateKey == d) s
                ],
                visits: [
                  for (final v in visits.valueOrNull ?? const <SalesVisit>[])
                    if (v.dateKey == d) v
                ],
                onChanged: repo == null || uid == null
                    ? null
                    : (v) => repo
                            .markAttendance(uid, widget.name, d, v)
                            .catchError((_) {
                          if (context.mounted) {
                            showError(context,
                                'Could not save. Check your connection and try again.');
                          }
                        }),
              ),
            ),
      ],
    );
  }
}

// ── Expenses ────────────────────────────────────────────────────────────────
class _ExpensesTab extends ConsumerStatefulWidget {
  const _ExpensesTab({required this.uid});
  final String? uid;

  @override
  ConsumerState<_ExpensesTab> createState() => _ExpensesTabState();
}

class _ExpensesTabState extends ConsumerState<_ExpensesTab> {
  final _scroll = ScrollController();
  final _amountCtl = TextEditingController();
  final _note = TextEditingController();
  String _category = 'travel';
  String _day = istDateKey();
  bool _saving = false;

  /// The pending claim being corrected; null for a new one.
  String? _editing;

  void _edit(SalesExpense? x) => setState(() {
        _editing = x?.id;
        _amountCtl.text = x == null ? '' : editNum(x.amount);
        _note.text = x?.note ?? '';
        _category =
            expenseCategories.containsKey(x?.category) ? x!.category : 'travel';
        _day = x?.dateKey ?? istDateKey();
      });

  @override
  void dispose() {
    _scroll.dispose();
    _amountCtl.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = ref
            .watch(
                fsExpensesProvider((istDaysAgo(60), istDateKey(), widget.uid)))
            .valueOrNull ??
        const <SalesExpense>[];
    double total(String s) =>
        _sum(rows.where((r) => r.status == s).map((r) => r.amount));
    final repo = ref.watch(fieldSalesRepositoryProvider);
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
      children: [
        Row(children: [
          Expanded(child: _Kpi('Pending', fmtInrCompact(total('pending')))),
          const SizedBox(width: 10),
          Expanded(child: _Kpi('Approved', fmtInrCompact(total('approved')))),
        ]),
        const SizedBox(height: 12),
        AppCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                  child: Text(
                      _editing == null ? 'New expense claim' : 'Edit claim',
                      style: AppText.section)),
              if (_editing != null)
                TextButton(
                    onPressed: () => _edit(null), child: const Text('Cancel')),
            ]),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey(_editing),
                  isExpanded: true,
                  initialValue: _category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [
                    for (final e in expenseCategories.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value))
                  ],
                  onChanged: (v) => setState(() => _category = v ?? _category),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                  child: AmountField(
                      controller: _amountCtl,
                      label: 'Amount',
                      formatters: rupeeInput,
                      error: isAmountOk(_amountCtl.text, maxExpense)
                          ? null
                          : 'Enter an amount up to ${fmtInr(maxExpense)}.',
                      onChanged: (_) => setState(() {}))),
            ]),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.event_rounded),
              label: Text('Date: ${fmtDateKey(_day)}'),
              onPressed: () async {
                final now = DateTime.now();
                final d = await showDatePicker(
                    context: context,
                    firstDate: now.subtract(const Duration(days: 60)),
                    lastDate: now,
                    initialDate: DateTime.parse('${_day}T12:00:00'));
                if (d != null) {
                  setState(() =>
                      _day = istDateKey(DateTime(d.year, d.month, d.day, 12)));
                }
              },
            ),
            const SizedBox(height: 10),
            TextField(
                controller: _note,
                maxLength: 300,
                decoration: const InputDecoration(labelText: 'Note')),
            BusyButton(
              label: _editing == null ? 'Submit claim' : 'Save changes',
              icon: Icons.receipt_long_rounded,
              busy: _saving,
              onPressed: repo == null ||
                      _amount(_amountCtl.text) == null ||
                      !isAmountOk(_amountCtl.text, maxExpense)
                  ? null
                  : () async {
                      setState(() => _saving = true);
                      try {
                        final id = _editing;
                        final amount = _amount(_amountCtl.text)!;
                        if (id == null) {
                          await repo.fileExpense(
                              _day, _category, amount, _note.text);
                        } else {
                          await repo.updateExpense(
                              id, _day, _category, amount, _note.text);
                        }
                        if (context.mounted) {
                          _edit(null);
                          showInfo(
                              context,
                              id == null
                                  ? 'Expense claim submitted.'
                                  : 'Expense claim updated.');
                        }
                      } catch (_) {
                        if (context.mounted) {
                          showError(context,
                              'Could not save. Check your connection and try again.');
                        }
                      } finally {
                        if (mounted) setState(() => _saving = false);
                      }
                    },
            ),
          ]),
        ),
        const SizedBox(height: 12),
        if (rows.isEmpty)
          const EmptyNote('No expense claims yet.',
              icon: Icons.receipt_long_outlined),
        for (final x in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              child: Row(children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            '${fmtInr(x.amount)} · ${expenseCategories[x.category] ?? x.category}',
                            style: AppText.body
                                .copyWith(fontWeight: FontWeight.w700)),
                        Text(
                            [
                              fmtDateKey(x.dateKey),
                              if (x.note.isNotEmpty) x.note
                            ].join(' · '),
                            style: AppText.label),
                        if (x.reviewNote != null)
                          Text(x.reviewNote!, style: AppText.label),
                      ]),
                ),
                StatusChip(_expenseLabel(x.status),
                    color: _expenseColor(x.status)),
                if (x.status == 'pending')
                  IconButton(
                    tooltip: 'Edit',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () {
                      _edit(x);
                      _scroll.jumpTo(0); // the form is at the top
                    },
                  ),
                if (x.status == 'pending')
                  IconButton(
                    tooltip: 'Delete',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () async {
                      if (repo == null ||
                          !await _confirm(
                              context, 'Delete this pending claim?')) {
                        return;
                      }
                      if (_editing == x.id) _edit(null);
                      repo.deleteExpense(x.id).catchError((_) {
                        if (context.mounted) {
                          showError(context, 'Could not delete.');
                        }
                      });
                    },
                  ),
              ]),
            ),
          ),
      ],
    );
  }
}

String _expenseLabel(String s) => switch (s) {
      'approved' => 'Approved',
      'rejected' => 'Rejected',
      _ => 'Pending',
    };

Color _expenseColor(String s) => switch (s) {
      'approved' => AppColors.good,
      'rejected' => AppColors.critical,
      _ => AppColors.warning,
    };
