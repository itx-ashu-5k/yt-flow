import 'package:flutter/foundation.dart';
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
import '../../widgets/yt_flow_logo.dart';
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
  bool _desktopRailExpanded = true;
  DateTime? _lastHomeTapAt;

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
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWindowsDesktop =
              !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
          final isDesktopWide = constraints.maxWidth >= 900 ||
              (isWindowsDesktop && constraints.maxWidth >= 700);
          final extendedRail =
              constraints.maxWidth >= 1120 && _desktopRailExpanded;

          void onSelectTab(int idx) {
            final prevIndex = ref.read(navigationTabProvider);
            ref.read(navigationTabProvider.notifier).selectTab(idx);
            if (idx == 0) {
              final now = DateTime.now();
              final isDoubleTap = prevIndex == 0 &&
                  _lastHomeTapAt != null &&
                  now.difference(_lastHomeTapAt!).inMilliseconds <= 450;
              _lastHomeTapAt = now;
              if (isDoubleTap) {
                ref.read(analyzerProvider.notifier).resetToHome();
                ref.read(homeResetTickProvider.notifier).trigger();
              }
            }
            if (idx == 2 || idx == 0) {
              _syncExternalDeletions();
            }
          }

          return Stack(
            children: [
              Scaffold(
                body: SafeArea(
                  child: Row(
                    children: [
                      if (isDesktopWide)
                        _DesktopSidebarRail(
                          selectedIndex: tabIndex,
                          activeDownloadCount: activeCount,
                          extended: extendedRail,
                          canToggleExpand: constraints.maxWidth >= 1120,
                          onToggleExpand: () => setState(
                            () => _desktopRailExpanded = !_desktopRailExpanded,
                          ),
                          onLogoResetHome: () {
                            ref.read(navigationTabProvider.notifier).selectTab(0);
                            ref.read(analyzerProvider.notifier).resetToHome();
                            ref.read(homeResetTickProvider.notifier).trigger();
                          },
                          onSelectTab: onSelectTab,
                          onOpenPrivateFolder: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const PrivateFolderScreen(),
                              ),
                            );
                          },
                        ),
                      Expanded(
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
                    ],
                  ),
                ),
                bottomNavigationBar: isDesktopWide
                    ? null
                    : Container(
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(color: c.cardBorder, width: 1),
                          ),
                        ),
                        child: NavigationBar(
                          selectedIndex: tabIndex,
                          onDestinationSelected: onSelectTab,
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
          );
        },
      ),
    );
  }
}

class _DesktopSidebarRail extends StatelessWidget {
  final int selectedIndex;
  final int activeDownloadCount;
  final bool extended;
  final bool canToggleExpand;
  final VoidCallback onToggleExpand;
  final VoidCallback onLogoResetHome;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onOpenPrivateFolder;

  const _DesktopSidebarRail({
    required this.selectedIndex,
    required this.activeDownloadCount,
    required this.extended,
    required this.canToggleExpand,
    required this.onToggleExpand,
    required this.onLogoResetHome,
    required this.onSelectTab,
    required this.onOpenPrivateFolder,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final items = [
      (icon: Icons.home_outlined, activeIcon: Icons.home_rounded, label: 'Home', badge: 0),
      (icon: Icons.download_outlined, activeIcon: Icons.download_rounded, label: 'Downloads', badge: activeDownloadCount),
      (icon: Icons.folder_outlined, activeIcon: Icons.folder_rounded, label: 'Files', badge: 0),
      (icon: Icons.settings_outlined, activeIcon: Icons.settings_rounded, label: 'Settings', badge: 0),
    ];

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: extended ? 228 : 76,
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(right: BorderSide(color: c.cardBorder, width: 1)),
      ),
      child: Column(
        crossAxisAlignment:
            extended ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(extended ? 12 : 8, 12, 8, 12),
            child: Row(
              mainAxisAlignment:
                  extended ? MainAxisAlignment.start : MainAxisAlignment.center,
              children: [
                if (canToggleExpand)
                  IconButton(
                    tooltip: extended ? 'Collapse sidebar' : 'Expand sidebar',
                    onPressed: onToggleExpand,
                    icon: Icon(Icons.menu_rounded, size: 22, color: c.ink),
                  ),
                if (extended) ...[
                  const SizedBox(width: 4),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: onLogoResetHome,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            const YtFlowLogo(size: 28),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                AppConstants.appName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.7,
                                  color: c.ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ] else if (!canToggleExpand) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: onLogoResetHome,
                    child: const YtFlowLogo(size: 28),
                  ),
                ],
              ],
            ),
          ),
          if (!extended && canToggleExpand)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onLogoResetHome,
                child: const YtFlowLogo(size: 28),
              ),
            ),
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: extended ? 12 : 10,
                vertical: 2,
              ),
              child: Material(
                color: selectedIndex == i ? c.softSurface : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onSelectTab(i),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: extended ? 12 : 8,
                      vertical: 11,
                    ),
                    child: Row(
                      mainAxisAlignment: extended
                          ? MainAxisAlignment.start
                          : MainAxisAlignment.center,
                      children: [
                        Badge(
                          isLabelVisible: items[i].badge > 0,
                          backgroundColor: c.accent,
                          textColor: Colors.white,
                          label: Text('${items[i].badge}'),
                          child: Icon(
                            selectedIndex == i
                                ? items[i].activeIcon
                                : items[i].icon,
                            size: 22,
                            color: selectedIndex == i
                                ? (isDark ? Colors.white : c.accent)
                                : c.ink.withValues(alpha: 0.78),
                          ),
                        ),
                        if (extended) ...[
                          const SizedBox(width: 18),
                          Expanded(
                            child: Text(
                              items[i].label,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: selectedIndex == i
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: c.ink,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: extended ? 16 : 14,
              vertical: 12,
            ),
            child: Divider(height: 1, color: c.cardBorder),
          ),
          if (extended)
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 16, 6),
              child: Text(
                'You',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: extended ? 12 : 10,
              vertical: 2,
            ),
            child: Tooltip(
              message: 'Private Folder',
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onOpenPrivateFolder,
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: extended ? 12 : 8,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisAlignment: extended
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.center,
                    children: [
                      Icon(Icons.lock_outline_rounded, size: 21, color: c.ink),
                      if (extended) ...[
                        const SizedBox(width: 18),
                        Expanded(
                          child: Text(
                            'Private Folder',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: c.ink,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          const Spacer(),
          if (extended)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Text(
                'YT Flow v${AppConstants.appVersion}',
                style: TextStyle(fontSize: 11.5, color: c.muted),
              ),
            ),
        ],
      ),
    );
  }
}
