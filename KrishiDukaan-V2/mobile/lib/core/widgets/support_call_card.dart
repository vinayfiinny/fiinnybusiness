import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_colors.dart';
import '../constants/app_config.dart';

class SupportCallCard extends StatelessWidget {
  const SupportCallCard({
    super.key,
    this.title = 'Need help with your order?',
    this.isHindi = false,
  });

  final String title;
  final bool isHindi;

  Future<void> _call(BuildContext context, String phone) async {
    try {
      if (await launchUrl(
        Uri(scheme: 'tel', path: phone),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // A device without a dialer may reject the tel scheme.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No calling app found on this device.')),
      );
    }
  }

  Widget _contact(BuildContext context, String label, String phone) {
    final display =
        '${phone.substring(0, 3)} ${phone.substring(3, 8)} ${phone.substring(8)}';
    return ListTile(
      leading: const Icon(Icons.call_outlined, color: AppColors.primary),
      title: Text(label, style: const TextStyle(fontSize: 12)),
      subtitle: Text(
        display,
        style: const TextStyle(
          color: AppColors.primary,
          fontWeight: FontWeight.w700,
          fontSize: 15,
        ),
      ),
      trailing: const Icon(Icons.arrow_outward, size: 18),
      onTap: () => _call(context, phone),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      color: AppColors.primaryContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFC5DDCB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          _contact(
            context,
            isHindi ? 'प्राथमिक' : 'Primary',
            AppConfig.supportPhone,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _contact(
            context,
            isHindi ? 'वैकल्पिक' : 'Secondary',
            AppConfig.secondarySupportPhone,
          ),
        ],
      ),
    );
  }
}
