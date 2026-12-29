import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../providers/analyzer_provider.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/pro_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/native_bridge.dart';
import 'about_screen.dart';
import 'privacy_policy_screen.dart';
import 'pro_upgrade_screen.dart';
import 'referral_screen.dart';
import 'storage_management_screen.dart';
import '../vault/private_folder_screen.dart';

/// Settings screen covering Theme, Font Style, Defaults, Network, Cookies, and Developer Info.
class SettingsScreen extends ConsumerWidget {
  final bool showAppBar;

  const SettingsScreen({super.key, this.showAppBar = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.ytColors;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final pro = ref.watch(proProvider);

    final body = LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final hPad = wide ? 28.0 : 16.0;
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 860 : double.infinity),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(hPad, wide ? 18 : 12, hPad, 28),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
              if (!showAppBar) ...[
                Text(
                  'Settings',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              Text(
                'Appearance, download defaults, network & storage',
                style: TextStyle(fontSize: 13, color: c.muted),
              ),
              const SizedBox(height: 16),
              InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ProUpgradeScreen(),
                    ),
                  );
                },
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: c.heroBackground,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: c.heroBorder),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        pro.isPro
                            ? Icons.verified_rounded
                            : Icons.workspace_premium_rounded,
                        color: c.heroForeground,
                        size: 26,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              pro.isPro ? '${pro.planLabel} Active' : 'YT Flow Pro',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: c.heroForeground,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              pro.isPro
                                  ? (pro.deviceCode.isNotEmpty
                                      ? 'Locked to ${pro.deviceCode} • 2K/4K & Playlists'
                                      : '2K/4K, Dubbed Languages & Playlists unlocked')
                                  : 'Unlock 2K/4K, Dubbed Audio & Playlists • From ₹${AppConstants.proMonthlyPriceInr}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: c.heroForeground.withValues(alpha: 0.8),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: c.heroForeground,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Card(
                child: ListTile(
                  leading: Icon(Icons.card_giftcard_rounded, color: c.ink),
                  title: const Text(
                    'Refer 5 Friends • Get Lifetime Free',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    'Device Code: ${settings.referralCode} (Locked)',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ReferralScreen(),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 18),
              const _SectionLabel('Appearance'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Theme Style',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<AppThemeStyle>(
                          segments: const [
                            ButtonSegment(
                              value: AppThemeStyle.blackWhite,
                              icon: Icon(Icons.contrast_rounded, size: 17),
                              label: Text('Black & White'),
                            ),
                            ButtonSegment(
                              value: AppThemeStyle.newPipeRed,
                              icon: Icon(Icons.palette_outlined, size: 17),
                              label: Text('NewPipe Red'),
                            ),
                          ],
                          selected: {settings.themeStyle},
                          onSelectionChanged: (s) =>
                              notifier.setThemeStyle(s.first),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'App Theme',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<ThemeMode>(
                          segments: const [
                            ButtonSegment(
                              value: ThemeMode.light,
                              icon: Icon(Icons.light_mode_outlined, size: 17),
                              label: Text('Light'),
                            ),
                            ButtonSegment(
                              value: ThemeMode.dark,
                              icon: Icon(Icons.dark_mode_outlined, size: 17),
                              label: Text('Dark'),
                            ),
                            ButtonSegment(
                              value: ThemeMode.system,
                              icon: Icon(Icons.brightness_auto_outlined, size: 17),
                              label: Text('System'),
                            ),
                          ],
                          selected: {settings.themeMode},
                          onSelectionChanged: (s) =>
                              notifier.setThemeMode(s.first),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Divider(),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.font_download_outlined),
                        title: const Text('Font Style'),
                        subtitle: Text(
                          '${settings.fontOption.label} • ${settings.fontOption.subtitle}',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _pickFontOption(context, ref, settings),
                      ),
                      const Divider(),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.public_rounded),
                        title: const Text('Trending Region'),
                        subtitle: Text(settings.regionLabel),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _pickRegionOption(context, ref, settings),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              const _SectionLabel('Download Defaults'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.high_quality_outlined),
                      title: const Text('Default Video Quality'),
                      subtitle: Text(
                        Formatters.resolutionLabel(settings.defaultVideoResolution),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _pickVideoQuality(context, ref, settings),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.movie_outlined),
                      title: const Text('Default Video Format'),
                      subtitle: Text(settings.defaultVideoFormat),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _pickVideoFormat(context, ref, settings),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.audiotrack_outlined),
                      title: const Text('Default Audio Format & Bitrate'),
                      subtitle: Text(
                        settings.defaultAudioFormat == 'MP3'
                            ? 'MP3 • ${settings.defaultAudioBitrateKbps} kbps'
                            : settings.defaultAudioFormat,
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _pickAudioDefaults(context, ref, settings),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: const Text('Download Location'),
                      subtitle: Text(settings.downloadLocation.label),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _pickDownloadLocation(context, ref, settings),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.downloading_rounded),
                      title: const Text('Simultaneous Downloads'),
                      subtitle: Text(settings.concurrentDownloadsLabel),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () =>
                          _pickMaxConcurrentDownloads(context, ref, settings),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const _SectionLabel('Network & Background'),
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      secondary: const Icon(Icons.wifi_rounded),
                      title: const Text('Wi-Fi Only Downloads'),
                      subtitle: const Text(
                        'Pause downloads automatically on mobile data',
                      ),
                      value: settings.wifiOnly,
                      onChanged: (v) => notifier.setWifiOnly(v),
                    ),
                    const Divider(),
                    SwitchListTile(
                      secondary: const Icon(Icons.sync_rounded),
                      title: const Text('Background Downloads'),
                      subtitle: const Text(
                        'Keep downloads running when YT Flow is minimized',
                      ),
                      value: settings.backgroundDownloads,
                      onChanged: (v) => notifier.setBackgroundDownloads(v),
                    ),
                    const Divider(),
                    SwitchListTile(
                      secondary: const Icon(Icons.notifications_outlined),
                      title: const Text('Download Notifications'),
                      subtitle: const Text(
                        'Show live progress & completion alerts',
                      ),
                      value: settings.notificationsEnabled,
                      onChanged: (v) async {
                        if (v) {
                          await NativeBridge.instance.requestPermissions();
                        }
                        await notifier.setNotificationsEnabled(v);
                      },
                    ),
                    const Divider(),
                    SwitchListTile(
                      secondary: const Icon(Icons.content_paste_search_rounded),
                      title: const Text('Clipboard Link Detection'),
                      subtitle: const Text(
                        'Prompt when a YouTube link is copied',
                      ),
                      value: settings.autoDetectClipboard,
                      onChanged: (v) => notifier.setAutoDetectClipboard(v),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const _SectionLabel('Privacy, Storage & History'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.lock_outline_rounded),
                      title: const Text('Private Folder (4-Digit PIN)'),
                      subtitle: const Text(
                        'Hidden downloads, PIN lock, change PIN & recovery',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PrivateFolderScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.cookie_outlined),
                      title: const Text('Session Cookies (IG / FB / YT)'),
                      subtitle: const Text(
                        'Optional: import browser cookies to bypass login walls & rate limits',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _openCookiesDialog(context),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.sd_storage_outlined),
                      title: const Text('Storage Management'),
                      subtitle: const Text(
                        'Inspect media usage & clear temporary cache',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const StorageManagementScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(Icons.history_toggle_off_rounded, color: c.danger),
                      title: Text(
                        'Clear Download History',
                        style: TextStyle(color: c.danger),
                      ),
                      subtitle: const Text(
                        'Remove completed & failed entries from history',
                      ),
                      onTap: () => _confirmClearHistory(context, ref),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const _SectionLabel('Information & Legal'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.privacy_tip_outlined),
                      title: const Text('Privacy Policy'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PrivacyPolicyScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.info_outline_rounded),
                      title: const Text('About YT Flow'),
                      subtitle: const Text(
                        'Version ${AppConstants.appVersion} • Developer: ${AppConstants.developerName}',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const AboutScreen(),
                          ),
                        );
                      },
                    ),
              ],
            ),
          ),
            ]),
          ),
        ),
      ],
    ),
          ),
        );
      },
    );

    if (showAppBar) {
      return Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: body,
      );
    }
    return body;
  }

  Future<void> _pickFontOption(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    final chosen = await showDialog<AppFontOption>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Select Font Style'),
        children: AppFontOption.values.map((opt) {
          final selected = settings.fontOption == opt;
          return ListTile(
            title: Text(
              opt.label,
              style: TextStyle(fontFamily: opt.resolveFontFamily()),
            ),
            subtitle: Text(opt.subtitle),
            trailing: Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
            ),
            onTap: () => Navigator.of(ctx).pop(opt),
          );
        }).toList(),
      ),
    );
    if (chosen != null) {
      await ref.read(settingsProvider.notifier).setFontOption(chosen);
    }
  }

  Future<void> _pickVideoQuality(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Default Video Quality'),
        children: AppConstants.standardVideoResolutions.map((res) {
          final selected = settings.defaultVideoResolution == res;
          return ListTile(
            title: Text(Formatters.resolutionLabel(res)),
            trailing: Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
            ),
            onTap: () => Navigator.of(ctx).pop(res),
          );
        }).toList(),
      ),
    );
    if (chosen != null) {
      await ref.read(settingsProvider.notifier).setDefaultVideoResolution(chosen);
    }
  }

  Future<void> _pickVideoFormat(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Default Video Format'),
        children: ['MP4', 'WebM'].map((fmt) {
          final selected = settings.defaultVideoFormat == fmt;
          return ListTile(
            title: Text(fmt),
            subtitle: Text(
              fmt == 'MP4'
                  ? 'Preferred for 144p–1080p compatibility'
                  : 'Used for 1440p/4K VP9 streams',
            ),
            trailing: Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
            ),
            onTap: () => Navigator.of(ctx).pop(fmt),
          );
        }).toList(),
      ),
    );
    if (chosen != null) {
      await ref.read(settingsProvider.notifier).setDefaultVideoFormat(chosen);
    }
  }

  Future<void> _pickAudioDefaults(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    String fmt = settings.defaultAudioFormat;
    int kbps = settings.defaultAudioBitrateKbps;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Default Audio Settings'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Format', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: ['MP3', 'M4A', 'OPUS'].map((f) {
                  return ChoiceChip(
                    label: Text(f),
                    selected: fmt == f,
                    onSelected: (_) => setLocal(() => fmt = f),
                  );
                }).toList(),
              ),
              if (fmt == 'MP3') ...[
                const SizedBox(height: 14),
                const Text(
                  'MP3 Bitrate',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: AppConstants.mp3BitratesKbps.map((b) {
                    return ChoiceChip(
                      label: Text('$b kbps'),
                      selected: kbps == b,
                      onSelected: (_) => setLocal(() => kbps = b),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      final n = ref.read(settingsProvider.notifier);
      await n.setDefaultAudioFormat(fmt);
      await n.setDefaultAudioBitrateKbps(kbps);
    }
  }

  Future<void> _pickDownloadLocation(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    final chosen = await showDialog<DownloadLocationOption>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Download Location'),
        children: DownloadLocationOption.values.map((opt) {
          final selected = settings.downloadLocation == opt;
          return ListTile(
            title: Text(opt.label),
            subtitle: Text(opt.subtitle),
            trailing: Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
            ),
            onTap: () => Navigator.of(ctx).pop(opt),
          );
        }).toList(),
      ),
    );
    if (chosen != null) {
      await ref.read(settingsProvider.notifier).setDownloadLocation(chosen);
    }
  }

  Future<void> _pickRegionOption(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Trending Region'),
        children: AppSettings.supportedRegions.map((r) {
          final selected = settings.kioskRegion == r.code;
          return ListTile(
            title: Text(r.name),
            subtitle: Text(r.code),
            trailing: Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
            ),
            onTap: () => Navigator.of(ctx).pop(r.code),
          );
        }).toList(),
      ),
    );
    if (chosen != null && chosen != settings.kioskRegion) {
      await ref.read(settingsProvider.notifier).setKioskRegion(chosen);
      final activeKiosk = ref.read(analyzerProvider).activeKioskId;
      await ref
          .read(analyzerProvider.notifier)
          .loadKioskFeed(activeKiosk, regionOverride: chosen);
    }
  }

  Future<void> _pickMaxConcurrentDownloads(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    const options = <int>[1, 2, 3, 5, 8, 12, 0];
    final chosen = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Simultaneous Downloads'),
        children: options.map((count) {
          final selected = settings.maxConcurrentDownloads == count;
          return ListTile(
            title: Text(
              count <= 0
                  ? 'Unlimited (All at once)'
                  : '$count ${count == 1 ? 'file' : 'files'} at once',
            ),
            subtitle: count <= 0
                ? const Text('Start every queued download immediately')
                : count == 3
                    ? const Text('Balanced speed & battery (Recommended)')
                    : null,
            trailing: Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
            ),
            onTap: () => Navigator.of(ctx).pop(count),
          );
        }).toList(),
      ),
    );
    if (chosen != null) {
      await ref
          .read(settingsProvider.notifier)
          .setMaxConcurrentDownloads(chosen);
    }
  }

  Future<void> _confirmClearHistory(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Download History'),
        content: const Text(
          'Clear completed and failed items from YT Flow history? Downloaded media files on your storage will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(downloadsProvider.notifier).clearFinishedHistory();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Download history cleared')),
        );
      }
    }
  }

  Future<void> _openCookiesDialog(BuildContext context) async {
    Map<dynamic, dynamic> status = const {};
    try {
      status = await NativeBridge.instance.getCookiesStatus();
    } catch (_) {}
    if (!context.mounted) return;

    final configured = status['configured'] == true;
    final count = (status['count'] as num?)?.toInt() ?? 0;
    final domains =
        (status['domains'] as List?)?.whereType<String>().join(', ') ?? '';

    final ctrl = TextEditingController();
    String defaultDomain = 'instagram.com';

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Session Cookies (Optional)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  configured
                      ? 'Active: $count cookies stored ($domains)'
                      : 'No custom cookies imported yet.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Paste Netscape cookies.txt content or a Cookie header (sessionid=...) to fix Instagram/Facebook login walls or age-restricted links.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final d in const [
                      ('instagram.com', 'Instagram'),
                      ('facebook.com', 'Facebook'),
                      ('youtube.com', 'YouTube'),
                    ])
                      ChoiceChip(
                        label: Text(d.$2),
                        selected: defaultDomain == d.$1,
                        onSelected: (_) => setLocal(() => defaultDomain = d.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  maxLines: 5,
                  minLines: 3,
                  decoration: const InputDecoration(
                    hintText:
                        '# Netscape HTTP Cookie File\n.instagram.com\tTRUE\t/\t...\n\nor\nsessionid=abc; csrftoken=xyz',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (configured)
              TextButton(
                onPressed: () async {
                  await NativeBridge.instance.clearCookies();
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Session cookies cleared')),
                    );
                  }
                },
                child: const Text('Clear Cookies'),
              ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final text = ctrl.text.trim();
                if (text.isEmpty) return;
                final res = await NativeBridge.instance.setCookies(
                  text,
                  defaultDomain: defaultDomain,
                );
                final savedCount = (res['count'] as num?)?.toInt() ?? 0;
                if (ctx.mounted) Navigator.of(ctx).pop();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        savedCount > 0
                            ? 'Imported $savedCount cookies cleanly'
                            : 'No valid cookies found in pasted text',
                      ),
                    ),
                  );
                }
              },
              child: const Text('Save Cookies'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;

  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: c.muted,
        ),
      ),
    );
  }
}
