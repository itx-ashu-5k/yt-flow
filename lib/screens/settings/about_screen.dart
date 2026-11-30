import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../services/native_bridge.dart';
import '../../widgets/yt_flow_logo.dart';

/// About YT Flow screen showing branding, version, developer website & free-forever notice.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  Future<void> _openWebsite(BuildContext context) async {
    final ok =
        await NativeBridge.instance.openExternalUrl(AppConstants.developerWebsite);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open browser')),
      );
    }
  }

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
                  const YtFlowLogo(size: 104),
                  const SizedBox(height: 16),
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
                  const SizedBox(height: 16),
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
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => _openWebsite(context),
                    icon: const Icon(Icons.language_rounded, size: 18),
                    label: const Text('Visit Developer Website'),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    AppConstants.developerWebsite,
                    style: TextStyle(fontSize: 12, color: c.muted),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Completely free utility — zero ads, zero subscriptions, and no locked features.',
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
                          'Developed by ${AppConstants.developerName} • ${AppConstants.developerWebsite}',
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
