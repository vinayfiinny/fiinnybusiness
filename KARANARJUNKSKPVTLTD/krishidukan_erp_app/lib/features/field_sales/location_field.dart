import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import 'field_sales_models.dart';
import 'location_service.dart';

/// The location to save with a record: [known], or a fresh fix. When there is
/// none, says why and offers to fix it. `go` is false when the user cancelled;
/// `fix` is null with `go` true only when they chose to save without one.
Future<({bool go, GeoFix? fix})> locate(
    BuildContext context, LocationService service,
    {GeoFix? known, required String title, bool canSkip = false}) async {
  if (known != null) return (go: true, fix: known);
  while (true) {
    final r = await service.acquire();
    if (r.fix != null) return (go: true, fix: r.fix);
    if (!context.mounted) return (go: false, fix: null);
    final again = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(r.issue!.message),
              // Stays open, so the user can come back and try again.
              if (r.issue!.inSettings)
                TextButton.icon(
                    onPressed: () => service.openSettings(r.issue!),
                    icon: const Icon(Icons.settings_outlined, size: 18),
                    label: const Text('Open settings')),
            ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          if (canSkip)
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Save without location')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Try again')),
        ],
      ),
    );
    if (again == null) return (go: false, fix: null);
    if (!again) return (go: true, fix: null);
    if (!context.mounted) return (go: false, fix: null);
  }
}

/// "Fetch location" for a shop: shows what was captured before it is saved.
class LocationField extends ConsumerStatefulWidget {
  const LocationField({super.key, required this.fix, required this.onChanged});
  final GeoFix? fix;
  final ValueChanged<GeoFix> onChanged;

  @override
  ConsumerState<LocationField> createState() => _LocationFieldState();
}

class _LocationFieldState extends ConsumerState<LocationField> {
  bool _busy = false;
  LocationIssue? _issue;

  Future<void> _fetch() async {
    setState(() => _busy = true);
    final r = await ref.read(locationServiceProvider).acquire();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _issue = r.issue;
    });
    if (r.fix != null) widget.onChanged(r.fix!);
  }

  @override
  Widget build(BuildContext context) {
    final fix = widget.fix;
    final issue = _issue;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OutlinedButton.icon(
        onPressed: _busy ? null : _fetch,
        icon: _busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(fix == null
                ? Icons.my_location_rounded
                : Icons.check_circle_rounded),
        label: Text(_busy
            ? 'Getting location…'
            : fix == null
                ? 'Fetch location'
                : 'Fetch location again'),
      ),
      if (fix != null)
        Text(
            '${fix.lat.toStringAsFixed(5)}, ${fix.lng.toStringAsFixed(5)} (within ${fix.accuracy ?? '?'} m)',
            style: AppText.label),
      if (issue != null) ...[
        Text(issue.message,
            style: AppText.label.copyWith(color: AppColors.critical)),
        if (issue.inSettings)
          TextButton(
              onPressed: () =>
                  ref.read(locationServiceProvider).openSettings(issue),
              child: const Text('Open settings')),
      ],
    ]);
  }
}
