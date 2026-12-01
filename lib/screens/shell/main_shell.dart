import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/media_analysis.dart';
import '../../providers/analyzer_provider.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/pro_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/playlist_sheet.dart';
import '../../widgets/update_dialog.dart';
import '../downloads/downloads_screen.dart';
import '../history/history_screen.dart';
import '../home/home_screen.dart';
import '../settings/pro_upgrade_screen.dart';
import '../settings/settings_screen.dart';

/// Root 4-tab navigation shell with clipboard detection and background lifecycle hooks.
class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell>
    with WidgetsBindingObserver {
  String? _shownPlaylistUrl;

  static const _tabs = [
    HomeScreen(),
    DownloadsScreen(),
    HistoryScreen(),
    SettingsScreen(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkClipboardForUrl();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        checkAndPromptForUpdate(context, ref);
        _checkPendingProNavigation();
      }
    });
  }

  Future<void> _checkPendingProNavigation() async {
    try {
      final openPro = await NativeBridge.instance.consumePendingProRoute();
      if (openPro && mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const ProUpgradeScreen()),
        );
      }
    } catch (_) {
      // Ignore in widget tests
    }
  }

  Future<void> _checkClipboardForUrl() async {
    final settings = ref.read(settingsProvider);
    if (!settings.autoDetectClipboard) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isNotEmpty && Formatters.looksLikeYouTubeUrl(text)) {
        final activeUrl = ref.read(analyzerProvider).activeVideo?.url;
        if (activeUrl != text) {
          ref.read(analyzerProvider.notifier).setClipboardCandidate(text);
        }
      }
    } catch (_) {
      // Ignore clipboard access denial in background or tests
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboardForUrl();
      ref.read(downloadsProvider.notifier).reloadFromDb();
      ref.read(proProvider.notifier).refresh();
      _checkPendingProNavigation();
    } else if (state == AppLifecycleState.paused) {
      final settings = ref.read(settingsProvider);
      if (!settings.backgroundDownloads) {
        ref.read(downloadsProvider.notifier).pauseAllActive();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _maybeOpenPlaylistSheet(AnalyzedPlaylist? playlist) {
    if (playlist == null || playlist.url == _shownPlaylistUrl) return;
    _shownPlaylistUrl = playlist.url;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => PlaylistBatchSheet(playlist: playlist),
      ).whenComplete(() {
        if (mounted) {
          ref.read(analyzerProvider.notifier).clearPlaylist();
        }
        _shownPlaylistUrl = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final tabIndex = ref.watch(navigationTabProvider);
    final downloads = ref.watch(downloadsProvider);
    final activeCount = downloads.where((d) => d.status.isActive).length;

    ref.listen<AnalyzedPlaylist?>(
      analyzerProvider.select((s) => s.activePlaylist),
      (_, next) => _maybeOpenPlaylistSheet(next),
    );

    return Scaffold(
      body: SafeArea(
        child: IndexedStack(
          index: tabIndex,
          children: _tabs,
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.cardBorder, width: 1)),
        ),
        child: NavigationBar(
          selectedIndex: tabIndex,
          onDestinationSelected: (idx) {
            ref.read(navigationTabProvider.notifier).selectTab(idx);
          },
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: activeCount > 0,
                label: Text('$activeCount'),
                child: const Icon(Icons.download_outlined),
              ),
              selectedIcon: Badge(
                isLabelVisible: activeCount > 0,
                label: Text('$activeCount'),
                child: const Icon(Icons.download_rounded),
              ),
              label: 'Downloads',
            ),
            const NavigationDestination(
              icon: Icon(Icons.history_outlined),
              selectedIcon: Icon(Icons.history_rounded),
              label: 'History',
            ),
            const NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }
}
