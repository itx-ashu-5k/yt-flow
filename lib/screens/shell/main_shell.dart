import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/media_analysis.dart';
import '../../providers/analyzer_provider.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/media_player_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/pro_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/built_in_player_overlay.dart';
import '../../widgets/playlist_sheet.dart';
import '../../utils/pro_clipboard_helper.dart';
import '../../widgets/pro_clipboard_dialog.dart';
import '../../widgets/update_dialog.dart';
import '../downloads/downloads_screen.dart';
import '../history/history_screen.dart';
import '../home/home_screen.dart';
import '../settings/pro_upgrade_screen.dart';
import '../settings/settings_screen.dart';
import '../vault/private_folder_screen.dart';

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

  String? _dismissedClipboardProKey;
  bool _modalPromptOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _runStartupChecks());
  }

  Future<void> _runStartupChecks() async {
    if (!mounted) return;
    _checkPendingProNavigation();
    await ref.read(proProvider.notifier).refresh();
    if (!mounted) return;
    // Detect clipboard Pro key & YouTube URLs immediately without waiting for network.
    await _checkClipboard();
    if (!mounted || _modalPromptOpen) return;
    _modalPromptOpen = true;
    try {
      await checkAndPromptForUpdate(context, ref);
    } finally {
      _modalPromptOpen = false;
    }
  }

  Future<void> _checkPendingProNavigation() async {
    try {
      final openPro = await NativeBridge.instance.consumePendingProRoute();
      if (openPro && mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const ProUpgradeScreen()),
        );
        return;
      }
      final openVault = await NativeBridge.instance.consumePendingVaultRoute();
      if (openVault && mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const PrivateFolderScreen()),
        );
      }
    } catch (_) {
      // Ignore in widget tests
    }
  }

  Future<void> _checkClipboard() async {
    final settings = ref.read(settingsProvider);
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty || !mounted) return;

      var deviceCode = settings.referralCode;
      try {
        final nativeCode = AppConstants.normalizeReferralCode(
          await NativeBridge.instance
              .getDeviceReferralCode()
              .timeout(const Duration(milliseconds: 500), onTimeout: () => ''),
        );
        if (nativeCode.isNotEmpty) {
          deviceCode = nativeCode;
        }
      } catch (_) {
        // Fallback to settings.referralCode in widget tests
      }
      if (!mounted) return;

      final proStatus = ref.read(proProvider);
      final proToken = ProClipboardHelper.shouldPromptForClipboardKey(
        text,
        proStatus,
        _dismissedClipboardProKey,
        currentDeviceCode: deviceCode,
      );
      if (proToken != null && mounted && !_modalPromptOpen) {
        _modalPromptOpen = true;
        try {
          final activated = await showProKeyClipboardDialog(context, ref, proToken);
          if (!activated) {
            _dismissedClipboardProKey = proToken;
          }
        } finally {
          _modalPromptOpen = false;
        }
        return;
      }

      if (settings.autoDetectClipboard && Formatters.looksLikeSupportedUrl(text)) {
        final extracted = Formatters.extractSupportedUrl(text);
        final activeUrl = ref.read(analyzerProvider).activeVideo?.url;
        if (activeUrl != extracted) {
          ref.read(analyzerProvider.notifier).setClipboardCandidate(extracted);
        }
      }
    } catch (_) {
      // Ignore clipboard access denial in background or tests
    }
  }

  Future<void> _syncExternalDeletions() async {
    final removedIds = await ref
        .read(downloadsProvider.notifier)
        .pruneMissingPublicDownloads();
    if (!mounted || removedIds.isEmpty) return;
    final playingId = ref.read(mediaPlayerProvider).currentItem?.id;
    if (playingId != null && removedIds.contains(playingId)) {
      await ref.read(mediaPlayerProvider.notifier).close();
    }
  }

  Future<void> _onAppResumed() async {
    await ref.read(downloadsProvider.notifier).reloadFromDb();
    if (!mounted) return;
    await _syncExternalDeletions();
    await ref.read(proProvider.notifier).refresh();
    if (!mounted) return;
    _checkPendingProNavigation();
    await _checkClipboard();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onAppResumed();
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
    final playerState = ref.watch(mediaPlayerProvider);
    final isPublicPlayerActive =
        playerState.isActive && !(playerState.currentItem?.isPrivate ?? false);
    final hasExpandedPlayer = isPublicPlayerActive &&
        playerState.displayMode != PlayerDisplayMode.mini;
    final hasMiniPlayer = isPublicPlayerActive &&
        playerState.displayMode == PlayerDisplayMode.mini &&
        !(playerState.currentItem?.isVideo ?? false);

    ref.listen<AnalyzedPlaylist?>(
      analyzerProvider.select((s) => s.activePlaylist),
      (_, next) => _maybeOpenPlaylistSheet(next),
    );

    return PopScope(
      canPop: !hasExpandedPlayer,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final playerNotifier = ref.read(mediaPlayerProvider.notifier);
        if (playerState.displayMode == PlayerDisplayMode.fullscreen ||
            (playerState.currentItem?.isVideo ?? false)) {
          playerNotifier.close();
        } else if (hasExpandedPlayer) {
          playerNotifier.minimize();
        }
      },
      child: Stack(
        children: [
          Scaffold(
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: IndexedStack(
                      index: tabIndex,
                      children: _tabs,
                    ),
                  ),
                  if (hasMiniPlayer) const BuiltInPlayerOverlay(),
                ],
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
                  if (idx == 2 || idx == 0) {
                    _syncExternalDeletions();
                  }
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
                      backgroundColor: c.accent,
                      textColor: Colors.white,
                      label: Text('$activeCount'),
                      child: const Icon(Icons.download_outlined),
                    ),
                    selectedIcon: Badge(
                      isLabelVisible: activeCount > 0,
                      backgroundColor: c.accent,
                      textColor: Colors.white,
                      label: Text('$activeCount'),
                      child: const Icon(Icons.download_rounded),
                    ),
                    label: 'Downloads',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.folder_outlined),
                    selectedIcon: Icon(Icons.folder_rounded),
                    label: 'Files',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings_rounded),
                    label: 'Settings',
                  ),
                ],
              ),
            ),
          ),
          if (hasExpandedPlayer) const BuiltInPlayerOverlay(),
        ],
      ),
    );
  }
}
