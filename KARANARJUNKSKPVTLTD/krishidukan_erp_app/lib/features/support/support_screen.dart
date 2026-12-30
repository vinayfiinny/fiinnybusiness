import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import '../../core/brand.dart';
import '../../widgets/form_bits.dart';
import '../../widgets/ui.dart';
import '../auth/install_watcher.dart';
import 'support_models.dart';
import 'support_repository.dart';

Future<void> openSupport(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => const SupportScreen()));

/// Straight to a new ticket, for a "Report a problem" button. The list of
/// tickets is underneath, so sending one shows it there.
Future<void> reportProblem(BuildContext context, {String? category}) {
  final nav = Navigator.of(context);
  nav.push(MaterialPageRoute<void>(builder: (_) => const SupportScreen()));
  return nav.push(MaterialPageRoute<void>(
      builder: (_) => NewTicketScreen(category: category)));
}

Color _statusColor(String s) => switch (s) {
      'in_progress' => AppColors.warning,
      'resolved' => AppColors.good,
      'closed' => AppColors.inkDim,
      _ => AppColors.primary,
    };

Color _priorityColor(String p) => switch (p) {
      'urgent' => AppColors.critical,
      'high' => AppColors.warning,
      _ => AppColors.inkDim,
    };

/// "App version" in the account screens. Tapping copies what support needs.
class AppVersionTile extends ConsumerWidget {
  const AppVersionTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(installInfoProvider).valueOrNull;
    if (info == null) return const SizedBox.shrink();
    return ListTile(
      leading: Icon(Icons.info_outline_rounded, color: AppColors.inkDim),
      title: Text('App version ${info.label}', style: AppText.body),
      subtitle:
          Text('Tap to copy the details for support', style: AppText.small),
      onTap: () async {
        await Clipboard.setData(ClipboardData(text: info.describe(Brand.name)));
        if (context.mounted) {
          showInfo(context, 'Copied. Paste it in your message to support.');
        }
      },
    );
  }
}

String _when(SupportTicket t) => t.createdAt == null
    ? 'Just now'
    : DateFormat('d MMM yyyy, h:mm a').format(t.createdAt!.toLocal());

/// The signed-in person's support tickets, with the support team's replies.
/// Live, and the same tickets as the web's Support Tickets page.
class SupportScreen extends ConsumerWidget {
  const SupportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tickets = ref.watch(myTicketsProvider);
    final rows = tickets.valueOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Support tickets')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const NewTicketScreen())),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New ticket'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
        children: [
          Text(
            'Facing a problem or need something? Raise a ticket. Our support team replies here.',
            style: AppText.label,
          ),
          const SizedBox(height: 12),
          if (tickets.hasError) ...[
            Text('Could not load your tickets. Check your connection.',
                style: AppText.body.copyWith(color: AppColors.critical)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => ref.invalidate(myTicketsProvider),
                child: const Text('Try again'),
              ),
            ),
          ] else if (rows == null)
            const Center(
                child: Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator()))
          else if (rows.isEmpty)
            const EmptyNote('No tickets yet.',
                icon: Icons.support_agent_rounded),
          for (final t in rows ?? const <SupportTicket>[])
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => TicketScreen(id: t.id))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.subject,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style:
                            AppText.body.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('${t.category} · ${_when(t)}', style: AppText.label),
                    const SizedBox(height: 8),
                    _Chips(t),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Chips extends StatelessWidget {
  const _Chips(this.t);
  final SupportTicket t;

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 6, runSpacing: 6, children: [
        if (t.pending)
          StatusChip('Waiting to send', color: AppColors.warning)
        else
          StatusChip(ticketStatuses[t.status]!, color: _statusColor(t.status)),
        StatusChip('${ticketPriorities[t.priority]} priority',
            color: _priorityColor(t.priority), dot: false),
        if (t.adminResponse.isNotEmpty)
          StatusChip('Replied', color: AppColors.good, dot: false),
      ]);
}

/// One ticket, live: the reply appears while it is open.
class TicketScreen extends ConsumerWidget {
  const TicketScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref
        .watch(myTicketsProvider)
        .valueOrNull
        ?.where((x) => x.id == id)
        .firstOrNull;
    final attachment = Uri.tryParse(t?.attachmentUrl ?? '');
    return Scaffold(
      appBar: AppBar(title: const Text('Ticket')),
      body: t == null
          ? const Center(child: EmptyNote('This ticket is not available.'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Text(t.subject, style: AppText.title),
                const SizedBox(height: 4),
                Text('${t.category} · ${_when(t)}', style: AppText.label),
                const SizedBox(height: 10),
                _Chips(t),
                const SectionHeader('What you wrote'),
                AppCard(
                    child: SizedBox(
                        width: double.infinity,
                        child:
                            SelectableText(t.description, style: AppText.body))),
                if (attachment != null && attachment.isScheme('https'))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.attach_file_rounded, size: 18),
                      label: Text(t.attachmentName.isEmpty
                          ? 'View attachment'
                          : t.attachmentName),
                      onPressed: () => launchUrl(attachment,
                          mode: LaunchMode.externalApplication),
                    ),
                  ),
                const SectionHeader('Reply from support'),
                AppCard(
                  child: SizedBox(
                    width: double.infinity,
                    child: t.adminResponse.isNotEmpty
                        ? SelectableText(t.adminResponse, style: AppText.body)
                        : Text(
                            t.finished
                                ? 'This ticket was closed without a written reply.'
                                : 'No reply yet. It will show here.',
                            style: AppText.label),
                  ),
                ),
              ],
            ),
    );
  }
}

class NewTicketScreen extends ConsumerStatefulWidget {
  const NewTicketScreen({super.key, this.category});
  final String? category;

  @override
  ConsumerState<NewTicketScreen> createState() => _NewTicketScreenState();
}

class _NewTicketScreenState extends ConsumerState<NewTicketScreen> {
  final _subject = TextEditingController();
  final _description = TextEditingController();
  late String _category = ticketCategories.contains(widget.category)
      ? widget.category!
      : ticketCategories[1];
  String _priority = 'medium';
  bool _tried = false;
  bool _saving = false;

  @override
  void dispose() {
    _subject.dispose();
    _description.dispose();
    super.dispose();
  }

  bool get _typed =>
      _subject.text.trim().isNotEmpty || _description.text.trim().isNotEmpty;

  Future<void> _send() async {
    final repo = ref.read(supportRepositoryProvider);
    if (_saving) return;
    setState(() => _tried = true);
    if (subjectProblem(_subject.text) != null ||
        descriptionProblem(_description.text) != null) {
      return;
    }
    if (repo == null) {
      showError(context, 'You are signed out. Sign in and try again.');
      return;
    }
    setState(() => _saving = true);
    try {
      final install = await ref.read(installInfoProvider.future);
      final sent = await repo.create(
        install: install,
        subject: _subject.text,
        category: _category,
        description: _description.text,
        priority: _priority,
      );
      if (!mounted) return;
      showInfo(
          context,
          sent
              ? 'Ticket sent. The reply will show here.'
              : 'No connection. The ticket is saved and will be sent when you are online.');
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      showError(context, 'Could not send the ticket. Try again.');
    }
  }

  Future<void> _leave() async {
    if (_saving) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard this ticket?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Keep writing')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Discard')),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_typed && !_saving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _leave();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('New ticket')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            TextField(
              controller: _subject,
              maxLength: ticketSubjectMax,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Subject *',
                hintText: 'e.g. Visit is not saving',
                errorText: _tried ? subjectProblem(_subject.text) : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                for (final c in ticketCategories)
                  DropdownMenuItem(value: c, child: Text(c))
              ],
              onChanged: (v) => setState(() => _category = v ?? _category),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _priority,
              decoration: const InputDecoration(labelText: 'Priority'),
              items: [
                for (final p in ticketPriorities.entries)
                  DropdownMenuItem(value: p.key, child: Text(p.value))
              ],
              onChanged: (v) => setState(() => _priority = v ?? _priority),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _description,
              maxLength: ticketDescriptionMax,
              minLines: 5,
              maxLines: 12,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'What happened? *',
                hintText: 'What you did, what you expected and what you saw.',
                alignLabelWithHint: true,
                errorText:
                    _tried ? descriptionProblem(_description.text) : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            Text(
              'Your name, role, business, app version and phone model are sent with it. To attach a photo or file, raise the ticket on the web.',
              style: AppText.label,
            ),
            const SizedBox(height: 16),
            BusyButton(
              label: 'Send ticket',
              icon: Icons.send_rounded,
              busy: _saving,
              onPressed: _send,
            ),
          ],
        ),
      ),
    );
  }
}
