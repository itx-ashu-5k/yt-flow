import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Privacy Policy & permitted-source usage notice for YT Flow.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy Policy')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PolicyItem(
                    title: '1. Local-First & Zero Tracking',
                    body:
                        'YT Flow operates entirely on your device. It does not collect analytics, personal profiles, crash telemetry, or account credentials, and contains zero advertisements or trackers.',
                    ink: c.ink,
                    muted: c.muted,
                  ),
                  const SizedBox(height: 14),
                  _PolicyItem(
                    title: '2. Network Requests',
                    body:
                        'YT Flow connects over HTTPS directly to the media endpoints of the link or search query you explicitly enter or share into the app. No intermediary proxy servers are used.',
                    ink: c.ink,
                    muted: c.muted,
                  ),
                  const SizedBox(height: 14),
                  _PolicyItem(
                    title: '3. Local Storage & Permissions',
                    body:
                        'Download history and app preferences are stored locally on your device. Files are saved to your chosen Movies, Music, Downloads, or App Private directory using Android MediaStore.',
                    ink: c.ink,
                    muted: c.muted,
                  ),
                  const SizedBox(height: 14),
                  _PolicyItem(
                    title: '4. Permitted Sources & No DRM Bypass',
                    body:
                        'YT Flow is built strictly for downloading permitted and personal offline media. It does not bypass DRM protection, paywalls, or private platform access controls.',
                    ink: c.ink,
                    muted: c.muted,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PolicyItem extends StatelessWidget {
  final String title;
  final String body;
  final Color ink;
  final Color muted;

  const _PolicyItem({
    required this.title,
    required this.body,
    required this.ink,
    required this.muted,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: ink,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          body,
          style: TextStyle(fontSize: 13.5, height: 1.48, color: muted),
        ),
      ],
    );
  }
}
