import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../widgets/form_bits.dart';
import '../../widgets/ui.dart';
import 'field_sales_models.dart';
import 'field_sales_repository.dart';
import 'month_bar.dart';
import 'sales_input.dart';

/// A rep's own monthly targets and progress. Live: an admin's change shows at
/// once, whether it was made in this app or on the web.
class RepTargetsTab extends ConsumerStatefulWidget {
  const RepTargetsTab({super.key, required this.uid});
  final String? uid;

  @override
  ConsumerState<RepTargetsTab> createState() => _RepTargetsTabState();
}

class _RepTargetsTabState extends ConsumerState<RepTargetsTab> {
  String _month = istDateKey().substring(0, 7);

  @override
  Widget build(BuildContext context) {
    final targets = ref.watch(fsTargetsProvider(_month));
    final target = targets.valueOrNull?[widget.uid] ?? const SalesTarget(0, 0);
    final achieved = ref.watch(fsAchievedProvider(_month));
    final mine = achieved.valueOrNull?[widget.uid];
    final visits = ref.watch(
      fsVisitsProvider(('$_month-01', monthEnd(_month), widget.uid)),
    );
    // Where the rules keep customers' payments from a rep, show what they
    // collected on their own visits, and say so.
    final ownVisits = mine != null && mine.payment == null;
    final collected = visits.valueOrNull?.fold<double>(
      0,
      (t, v) => t + (v.collectedAmount ?? 0),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
      children: [
        MonthBar(month: _month, onChanged: (m) => setState(() => _month = m)),
        const SizedBox(height: 8),
        if (targets.hasError)
          Text(
            'Could not load your target. Check your connection.',
            style: AppText.body.copyWith(color: AppColors.critical),
          ),
        if (target.carried)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              "This is last month's target. It applies until a new one is set.",
              style: AppText.label,
            ),
          ),
        AppCard(
          child: TargetProgress(
            icon: Icons.receipt_long_rounded,
            label: 'Invoice target',
            target: target.invoice,
            achieved: mine?.invoice,
            failed: achieved.hasError,
            note: 'Bills of your assigned customers, after returns.',
          ),
        ),
        const SizedBox(height: 12),
        AppCard(
          child: TargetProgress(
            icon: Icons.payments_rounded,
            label: 'Payment target',
            target: target.payment,
            achieved: ownVisits ? collected : mine?.payment,
            failed: achieved.hasError || (ownVisits && visits.hasError),
            note: ownVisits
                ? 'What you collected on your visits. Your admin also sees payments made directly to the office.'
                : 'Money received from your assigned customers this month, on your visits or at the office.',
          ),
        ),
      ],
    );
  }
}

/// Every rep's targets and progress, for the admin, who can also set them.
class TeamTargetsTab extends ConsumerStatefulWidget {
  const TeamTargetsTab({super.key, required this.reps});
  final List<Rep> reps;

  @override
  ConsumerState<TeamTargetsTab> createState() => _TeamTargetsTabState();
}

class _TeamTargetsTabState extends ConsumerState<TeamTargetsTab> {
  String _month = istDateKey().substring(0, 7);

  @override
  Widget build(BuildContext context) {
    final targets = ref.watch(fsTargetsProvider(_month));
    final achieved = ref.watch(fsAchievedProvider(_month));
    final repo = ref.watch(fieldSalesRepositoryProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      children: [
        MonthBar(
          month: _month,
          latest: nextMonth(istDateKey().substring(0, 7)),
          onChanged: (m) => setState(() => _month = m),
        ),
        const SizedBox(height: 8),
        if (targets.hasError)
          Text(
            'Could not load targets. Check your connection.',
            style: AppText.body.copyWith(color: AppColors.critical),
          )
        else if (!targets.hasValue)
          const Center(child: CircularProgressIndicator())
        else if (widget.reps.isEmpty)
          const EmptyNote('No sales users yet.', icon: Icons.flag_outlined)
        else
          for (final r in widget.reps)
            _repCard(r, targets.value![r.uid], achieved, repo),
      ],
    );
  }

  Widget _repCard(
    Rep r,
    SalesTarget? t,
    AsyncValue<Map<String, SalesAchieved>> achieved,
    FieldSalesRepository? repo,
  ) {
    final done = achieved.valueOrNull?[r.uid];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                InitialAvatar(r.name, size: 34),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.name, style: AppText.section),
                      if (t?.carried ?? false)
                        Text("Last month's target", style: AppText.label),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Edit target',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: repo == null
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          builder: (_) => _TargetDialog(
                            rep: r,
                            month: _month,
                            current: t,
                            repo: repo,
                          ),
                        ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TargetProgress(
              label: 'Invoice target',
              target: t?.invoice ?? 0,
              achieved: done?.invoice,
              failed: achieved.hasError,
            ),
            const SizedBox(height: 14),
            TargetProgress(
              label: 'Payment target',
              target: t?.payment ?? 0,
              achieved: done?.payment,
              failed: achieved.hasError,
            ),
          ],
        ),
      ),
    );
  }
}

/// "₹3.2L of ₹5L", a bar, and what is left.
class TargetProgress extends StatelessWidget {
  const TargetProgress({
    super.key,
    required this.label,
    required this.target,
    required this.achieved,
    this.failed = false,
    this.icon,
    this.note,
  });
  final String label;
  final double target;

  /// Null while loading.
  final double? achieved;
  final bool failed;
  final IconData? icon;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final done = achieved;
    final pct = done == null || target <= 0 ? null : done / target;
    final color = pct == null || pct < 0.5
        ? AppColors.critical
        : pct < 1
        ? AppColors.warning
        : AppColors.good;
    final left = done == null ? 0 : target - done;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (icon != null) ...[
              IconBadge(icon: icon!, color: AppColors.primary, size: 30),
              const SizedBox(width: 10),
            ],
            Expanded(child: Text(label, style: AppText.label)),
            if (pct != null)
              Text(
                '${(pct * 100).floor()}%',
                style: AppText.body.copyWith(
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: done == null ? (failed ? '—' : '…') : fmtInrCompact(done),
                style: AppText.title,
              ),
              TextSpan(
                text: target > 0
                    ? '  of ${fmtInrCompact(target)}'
                    : '  achieved · no target set',
                style: AppText.label,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: (pct ?? 0).clamp(0, 1).toDouble(),
            minHeight: 8,
            color: color,
            backgroundColor: AppColors.border,
          ),
        ),
        if (pct != null) ...[
          const SizedBox(height: 6),
          Text(
            left > 0 ? '${fmtInrCompact(left)} to go' : 'Target reached',
            style: AppText.label,
          ),
        ],
        if (failed && done == null) ...[
          const SizedBox(height: 6),
          Text(
            'Could not load what was achieved. Check your connection.',
            style: AppText.label.copyWith(color: AppColors.critical),
          ),
        ],
        if (note != null) ...[
          const SizedBox(height: 6),
          Text(note!, style: AppText.label),
        ],
      ],
    );
  }
}

class _TargetDialog extends StatefulWidget {
  const _TargetDialog({
    required this.rep,
    required this.month,
    required this.current,
    required this.repo,
  });
  final Rep rep;
  final String month;
  final SalesTarget? current;
  final FieldSalesRepository repo;

  @override
  State<_TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends State<_TargetDialog> {
  late final _invoice = TextEditingController(
    text: editNum(widget.current?.invoice ?? 0),
  );
  late final _payment = TextEditingController(
    text: editNum(widget.current?.payment ?? 0),
  );
  bool _saving = false;

  @override
  void dispose() {
    _invoice.dispose();
    _payment.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.repo.setTarget(
        widget.rep,
        widget.month,
        parseAmount(_invoice.text),
        parseAmount(_payment.text),
      );
      if (!mounted) return;
      Navigator.pop(context);
      showInfo(context, 'Target saved for ${widget.rep.name}.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      showError(
        context,
        'Could not save. Check your connection and try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${widget.rep.name}, ${fmtMonth(widget.month)}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 6),
          for (final (i, c) in [_invoice, _payment].indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            AmountField(
              controller: c,
              label: i == 0 ? 'Invoice target' : 'Payment target',
              formatters: rupeeInput,
              error: isAmountOk(c.text, maxTarget)
                  ? null
                  : 'Enter an amount up to ${fmtInr(maxTarget)}.',
              onChanged: (_) => setState(() {}),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _saving ||
                !isAmountOk(_invoice.text, maxTarget) ||
                !isAmountOk(_payment.text, maxTarget)
            ? null
            : _save,
        child: Text(_saving ? 'Saving…' : 'Save'),
      ),
    ],
  );
}
