import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/yt_flow_logo.dart';

/// About YT Flow screen showing branding, version, free-forever pledge & developer credit.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Scaffold(
      appBar: AppBar(title: const Text('About YT Flow')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
              child: Column(
                children: [
                  const YtFlowLogo(size: 112),
                  const SizedBox(height: 14),
                  Text(
                    AppConstants.appName,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Version ${AppConstants.appVersion}',
                    style: TextStyle(fontSize: 13.5, color: c.muted),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: c.softSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.cardBorder),
                    ),
                    child: Text(
                      'Developer: ${AppConstants.developerName}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Completely free and open-minded utility — zero ads, zero subscriptions, and no locked features.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, height: 1.45, color: c.muted),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                const ListTile(
                  leading: Icon(Icons.bolt_rounded),
                  title: Text('Lightweight Media Engine'),
                  subtitle: Text(
                    'Powered by NewPipeExtractor (GPLv3+), Android MediaMuxer, MediaCodec & LAME MP3 (LGPL).',
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.article_outlined),
                  title: const Text('Open-Source Licenses'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    showLicensePage(
                      context: context,
                      applicationName: AppConstants.appName,
                      applicationVersion: AppConstants.appVersion,
                      applicationLegalese:
                          'Developed by ${AppConstants.developerName}',
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
