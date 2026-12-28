import 'dart:async';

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
import '../../providers/search_history_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/native_bridge.dart';
import '../../utils/pro_clipboard_helper.dart';
import '../../widgets/built_in_player_overlay.dart';
import '../../widgets/newpipe_drawer.dart';
import '../../widgets/playlist_sheet.dart';
import '../../widgets/pro_clipboard_dialog.dart';
import '../../widgets/update_dialog.dart';
import '../../widgets/url_analyzer_card.dart';
import '../../widgets/yt_flow_logo.dart';
import '../downloads/downloads_screen.dart';
import '../history/history_screen.dart';
import '../home/home_screen.dart';
import '../search/search_screen.dart';
import '../settings/pro_upgrade_screen.dart';
import '../settings/referral_screen.dart';
import '../settings/settings_screen.dart';
import '../vault/private_folder_screen.dart';

/// Root 3-Tab Top Navigation Shell (`Home`, `Downloads`, `Files`) with Left
/// Navigation Drawer (`☰`), dedicated Search screen (`🔍`), AppBar Private Vault (`🔒`),
/// and dual-theme support (Black & White Default + NewPipe Red).
class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final TabController _tabController;
  String? _shownPlaylistUrl;
  String? _dismissedClipboardProKey;
  bool _modalPromptOpen = false;
  bool _desktopRailExpanded = true;
  DateTime? _lastHomeTapAt;

  static const _tabs = [
    HomeScreen(),
    DownloadsScreen(),
    HistoryScreen(),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_onTabSwipeOrTap);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _runStartupChecks());
  }

  void _onTabSwipeOrTap() {
    if (_tabController.indexIsChanging) return;
    final idx = _tabController.index;
    final current = ref.read(navigationTabProvider);
    if (idx != current) {
      ref.read(navigationTabProvider.notifier).selectTab(idx);
      if (idx == 2 || idx == 0) {
        _syncExternalDeletions();
      }
    }
  }

  Future<void> _runStartupChecks() async {
    if (!mounted) return;
    // Always open on default Home section cleanly & load feed in background
    final analyzer = ref.read(analyzerProvider);
    if (analyzer.kioskResults.isEmpty &&
        !analyzer.isKioskLoading &&
        analyzer.searchResults.isEmpty &&
        analyzer.activeVideo == null) {
      unawaited(ref.read(analyzerProvider.notifier).loadKioskFeed('home'));
    }

    _checkPendingProNavigation();
    await ref.read(proProvider.notifier).refresh();
    if (!mounted) return;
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
    } catch (_) {}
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
      } catch (_) {}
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
          final activated =
              await showProKeyClipboardDialog(context, ref, proToken);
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
    } catch (_) {}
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
    _tabController.removeListener(_onTabSwipeOrTap);
    _tabController.dispose();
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

  void _openSearchScreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NewPipeSearchScreen(
          initialQuery: ref.read(analyzerProvider).inputText,
        ),
      ),
    );
  }

  void _openPrivateFolder() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const PrivateFolderScreen(),
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const SettingsScreen(showAppBar: true),
      ),
    );
  }

  void _selectTabWithReset(int idx) {
    final safeIdx = idx.clamp(0, 2);
    final prevIndex = ref.read(navigationTabProvider);
    ref.read(navigationTabProvider.notifier).selectTab(safeIdx);
    if (_tabController.index != safeIdx) {
      _tabController.animateTo(safeIdx);
    }
    if (safeIdx == 0) {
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
    if (safeIdx == 2 || safeIdx == 0) {
      _syncExternalDeletions();
    }
  }

  String _appBarTitle(int tabIndex, AnalyzerState analyzer) {
    return switch (tabIndex) {
      0 => analyzer.activeVideo != null
          ? analyzer.activeVideo!.uploader
          : (analyzer.searchResults.isNotEmpty
              ? 'Results: ${analyzer.searchQuery ?? ''}'
              : analyzer.activeKioskTitle),
      1 => 'Downloads',
      2 => 'History & Files',
      _ => AppConstants.appName,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final tabIndex = ref.watch(navigationTabProvider).clamp(0, 2);
    final analyzer = ref.watch(analyzerProvider);
    final downloads = ref.watch(downloadsProvider);
    final pro = ref.watch(proProvider);
    final activeCount = downloads.where((d) => d.status.isActive).length;
    final playerState = ref.watch(mediaPlayerProvider);
    final isPublicPlayerActive =
        playerState.isActive && !(playerState.currentItem?.isPrivate ?? false);
    final hasExpandedPlayer = isPublicPlayerActive &&
        playerState.displayMode != PlayerDisplayMode.mini;
    final hasMiniPlayer = isPublicPlayerActive &&
        playerState.displayMode == PlayerDisplayMode.mini &&
        !(playerState.currentItem?.isVideo ?? false);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    ref.listen<int>(navigationTabProvider, (_, next) {
      final safe = next.clamp(0, 2);
      if (_tabController.index != safe) {
        _tabController.animateTo(safe);
      }
    });

    ref.listen<AnalyzedPlaylist?>(
      analyzerProvider.select((s) => s.activePlaylist),
      (_, next) => _maybeOpenPlaylistSheet(next),
    );

    return PopScope(
      canPop: !hasExpandedPlayer &&
          !(tabIndex == 0 &&
              (analyzer.activeVideo != null ||
                  analyzer.searchResults.isNotEmpty)),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final playerNotifier = ref.read(mediaPlayerProvider.notifier);
        if (playerState.displayMode == PlayerDisplayMode.fullscreen ||
            (playerState.currentItem?.isVideo ?? false)) {
          playerNotifier.close();
          return;
        }
        if (hasExpandedPlayer) {
          playerNotifier.minimize();
          return;
        }
        if (tabIndex == 0 &&
            (analyzer.activeVideo != null ||
                analyzer.searchResults.isNotEmpty)) {
          ref.read(analyzerProvider.notifier).resetToHome();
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

          if (isDesktopWide) {
            return Stack(
              children: [
                Scaffold(
                  body: SafeArea(
                    child: Row(
                      children: [
                        _DesktopSidebarRail(
                          selectedIndex: tabIndex,
                          activeKioskId: analyzer.activeKioskId,
                          activeDownloadCount: activeCount,
                          isPro: pro.isPro,
                          extended: extendedRail,
                          canToggleExpand: constraints.maxWidth >= 1120,
                          onToggleExpand: () => setState(
                            () => _desktopRailExpanded = !_desktopRailExpanded,
                          ),
                          onSelectTab: _selectTabWithReset,
                          onSelectKiosk: (id) {
                            _selectTabWithReset(0);
                            ref
                                .read(analyzerProvider.notifier)
                                .loadKioskFeed(id);
                          },
                          onOpenPrivateFolder: _openPrivateFolder,
                          onOpenPro: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const ProUpgradeScreen(),
                              ),
                            );
                          },
                          onOpenSettings: _openSettings,
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              _DesktopTopBar(
                                analyzer: analyzer,
                                searchHistory: ref.watch(searchHistoryProvider),
                                isWindowsDesktop: isWindowsDesktop,
                                isDark: isDark,
                                isPro: pro.isPro,
                                onToggleTheme: () {
                                  ref.read(settingsProvider.notifier).setThemeMode(
                                        isDark
                                            ? ThemeMode.light
                                            : ThemeMode.dark,
                                      );
                                },
                                onOpenPrivateFolder: _openPrivateFolder,
                                onOpenPro: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => const ProUpgradeScreen(),
                                    ),
                                  );
                                },
                              ),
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
                ),
                if (hasExpandedPlayer) const BuiltInPlayerOverlay(),
              ],
            );
          }

          return Stack(
            children: [
              Scaffold(
                drawer: NewPipeDrawer(
                  activeTab: tabIndex,
                  activeKioskId: analyzer.activeKioskId,
                  activeDownloadCount: activeCount,
                  isPro: pro.isPro,
                  onSelectTab: (idx) {
                    Navigator.of(context).pop();
                    _selectTabWithReset(idx);
                  },
                  onSelectKiosk: (kioskId) {
                    Navigator.of(context).pop();
                    _selectTabWithReset(0);
                    ref.read(analyzerProvider.notifier).loadKioskFeed(kioskId);
                  },
                  onOpenPrivateFolder: () {
                    Navigator.of(context).pop();
                    _openPrivateFolder();
                  },
                  onOpenPro: () {
                    Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ProUpgradeScreen(),
                      ),
                    );
                  },
                  onOpenRefer: () {
                    Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ReferralScreen(),
                      ),
                    );
                  },
                  onOpenSettings: () {
                    Navigator.of(context).pop();
                    _openSettings();
                  },
                ),
                appBar: AppBar(
                  title: GestureDetector(
                    onTap: () {
                      if (tabIndex == 0 &&
                          (analyzer.activeVideo != null ||
                              analyzer.searchResults.isNotEmpty)) {
                        ref.read(analyzerProvider.notifier).resetToHome();
                        ref.read(homeResetTickProvider.notifier).trigger();
                      }
                    },
                    child: Text(
                      _appBarTitle(tabIndex, analyzer),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'Search or Paste Link',
                      onPressed: _openSearchScreen,
                      icon: const Icon(Icons.search_rounded),
                    ),
                    IconButton(
                      tooltip: 'Private Folder',
                      onPressed: _openPrivateFolder,
                      icon: const Icon(Icons.lock_outline_rounded),
                    ),
                    IconButton(
                      tooltip: 'Toggle theme',
                      onPressed: () {
                        ref.read(settingsProvider.notifier).setThemeMode(
                              isDark ? ThemeMode.light : ThemeMode.dark,
                            );
                      },
                      icon: Icon(
                        isDark
                            ? Icons.light_mode_rounded
                            : Icons.dark_mode_rounded,
                      ),
                    ),
                  ],
                  bottom: TabBar(
                    controller: _tabController,
                    onTap: _selectTabWithReset,
                    indicatorWeight: 3,
                    tabs: [
                      const Tab(icon: Icon(Icons.home_rounded)),
                      Tab(
                        icon: Badge(
                          isLabelVisible: activeCount > 0,
                          backgroundColor: c.accent,
                          textColor: c.accentForeground,
                          label: Text('$activeCount'),
                          child: const Icon(Icons.download_rounded),
                        ),
                      ),
                      const Tab(icon: Icon(Icons.folder_rounded)),
                    ],
                  ),
                ),
                body: Column(
                  children: [
                    Expanded(
                      child: TabBarView(
                        controller: _tabController,
                        children: _tabs,
                      ),
                    ),
                    if (hasMiniPlayer) const BuiltInPlayerOverlay(),
                  ],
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

class _DesktopTopBar extends ConsumerWidget {
  final AnalyzerState analyzer;
  final List<String> searchHistory;
  final bool isWindowsDesktop;
  final bool isDark;
  final bool isPro;
  final VoidCallback onToggleTheme;
  final VoidCallback onOpenPrivateFolder;
  final VoidCallback onOpenPro;

  const _DesktopTopBar({
    required this.analyzer,
    required this.searchHistory,
    required this.isWindowsDesktop,
    required this.isDark,
    required this.isPro,
    required this.onToggleTheme,
    required this.onOpenPrivateFolder,
    required this.onOpenPro,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.ytColors;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      decoration: BoxDecoration(
        color: c.headerBg,
        border: Border(bottom: BorderSide(color: c.cardBorder, width: 1)),
      ),
      child: Row(
        children: [
          const Spacer(),
          Expanded(
            flex: 6,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: UrlAnalyzerCard(
                initialText: analyzer.inputText,
                isLoading: analyzer.isLoading,
                errorText: analyzer.errorMessage,
                clipboardCandidate: analyzer.clipboardCandidate,
                searchHistory: searchHistory,
                compactDesktopBar: true,
                onRemoveHistoryItem: (q) =>
                    ref.read(searchHistoryProvider.notifier).removeEntry(q),
                onClearHistory: () =>
                    ref.read(searchHistoryProvider.notifier).clearAll(),
                onDismissClipboard: () => ref
                    .read(analyzerProvider.notifier)
                    .dismissClipboardCandidate(),
                onAnalyze: (input) {
                  ref.read(navigationTabProvider.notifier).selectTab(0);
                  ref.read(analyzerProvider.notifier).analyze(input);
                },
              ),
            ),
          ),
          const Spacer(),
          if (isWindowsDesktop)
            IconButton(
              tooltip: 'Open Downloads Folder',
              onPressed: () => NativeBridge.instance.revealInExplorer(''),
              icon: Icon(Icons.folder_open_rounded, color: c.headerFg),
            ),
          IconButton(
            tooltip: 'Private Folder',
            onPressed: onOpenPrivateFolder,
            icon: Icon(Icons.lock_outline_rounded, color: c.headerFg),
          ),
          IconButton(
            tooltip: 'Toggle theme',
            onPressed: onToggleTheme,
            icon: Icon(
              isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
              color: c.headerFg,
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onOpenPro,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: c.headerFg.withValues(alpha: isPro ? 0.18 : 0.10),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: c.headerFg.withValues(alpha: 0.25),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isPro
                        ? Icons.verified_rounded
                        : Icons.workspace_premium_rounded,
                    size: 16,
                    color: c.headerFg,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    isPro ? 'PRO' : 'Get Pro',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.headerFg,
                    ),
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

class _DesktopSidebarRail extends StatelessWidget {
  final int selectedIndex;
  final String activeKioskId;
  final int activeDownloadCount;
  final bool isPro;
  final bool extended;
  final bool canToggleExpand;
  final VoidCallback onToggleExpand;
  final ValueChanged<int> onSelectTab;
  final ValueChanged<String> onSelectKiosk;
  final VoidCallback onOpenPrivateFolder;
  final VoidCallback onOpenPro;
  final VoidCallback onOpenSettings;

  const _DesktopSidebarRail({
    required this.selectedIndex,
    required this.activeKioskId,
    required this.activeDownloadCount,
    required this.isPro,
    required this.extended,
    required this.canToggleExpand,
    required this.onToggleExpand,
    required this.onSelectTab,
    required this.onSelectKiosk,
    required this.onOpenPrivateFolder,
    required this.onOpenPro,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final items = [
      (icon: Icons.home_rounded, label: 'Home', idx: 0, badge: 0),
      (
        icon: Icons.download_rounded,
        label: 'Downloads',
        idx: 1,
        badge: activeDownloadCount,
      ),
      (icon: Icons.folder_rounded, label: 'History & Files', idx: 2, badge: 0),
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
          Container(
            height: 67,
            color: c.headerBg,
            padding: EdgeInsets.symmetric(horizontal: extended ? 12 : 8),
            child: Row(
              mainAxisAlignment:
                  extended ? MainAxisAlignment.start : MainAxisAlignment.center,
              children: [
                if (canToggleExpand)
                  IconButton(
                    tooltip: extended ? 'Collapse sidebar' : 'Expand sidebar',
                    onPressed: onToggleExpand,
                    icon: Icon(Icons.menu_rounded, color: c.headerFg),
                  ),
                if (extended) ...[
                  const SizedBox(width: 4),
                  const YtFlowLogo(size: 26),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      AppConstants.appName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: c.headerFg,
                      ),
                    ),
                  ),
                ] else if (!canToggleExpand)
                  const YtFlowLogo(size: 28),
              ],
            ),
          ),
          const SizedBox(height: 8),
          for (final item in items)
            _railButton(
              context,
              icon: item.icon,
              label: item.label,
              selected: selectedIndex == item.idx &&
                  (item.idx != 0 || activeKioskId == 'home'),
              badge: item.badge,
              onTap: () => item.idx == 0
                  ? onSelectKiosk('home')
                  : onSelectTab(item.idx),
            ),
          if (extended) ...[
            const Divider(height: 16),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 16, 4),
              child: Text(
                'EXPLORE',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: c.muted,
                ),
              ),
            ),
            _railButton(
              context,
              icon: Icons.local_fire_department_rounded,
              label: 'Trending',
              selected: selectedIndex == 0 && activeKioskId == 'trending',
              onTap: () => onSelectKiosk('trending'),
            ),
            _railButton(
              context,
              icon: Icons.sports_esports_rounded,
              label: 'Gaming trends',
              selected: selectedIndex == 0 && activeKioskId == 'gaming',
              onTap: () => onSelectKiosk('gaming'),
            ),
            _railButton(
              context,
              icon: Icons.music_note_rounded,
              label: 'Trending music',
              selected: selectedIndex == 0 && activeKioskId == 'music',
              onTap: () => onSelectKiosk('music'),
            ),
            _railButton(
              context,
              icon: Icons.movie_rounded,
              label: 'Trending movies',
              selected: selectedIndex == 0 && activeKioskId == 'movies',
              onTap: () => onSelectKiosk('movies'),
            ),
            _railButton(
              context,
              icon: Icons.podcasts_rounded,
              label: 'Podcasts',
              selected: selectedIndex == 0 && activeKioskId == 'podcasts',
              onTap: () => onSelectKiosk('podcasts'),
            ),
            _railButton(
              context,
              icon: Icons.live_tv_rounded,
              label: 'Live',
              selected: selectedIndex == 0 && activeKioskId == 'live',
              onTap: () => onSelectKiosk('live'),
            ),
          ],
          const Divider(height: 16),
          _railButton(
            context,
            icon: Icons.lock_outline_rounded,
            label: 'Private Folder',
            selected: false,
            onTap: onOpenPrivateFolder,
          ),
          _railButton(
            context,
            icon: isPro ? Icons.verified_rounded : Icons.workspace_premium_rounded,
            label: isPro ? 'Pro Active' : 'YT Flow Pro',
            selected: false,
            onTap: onOpenPro,
          ),
          _railButton(
            context,
            icon: Icons.settings_rounded,
            label: 'Settings',
            selected: false,
            onTap: onOpenSettings,
          ),
          const Spacer(),
          if (extended)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Text(
                'YT Flow v${AppConstants.appVersion}',
                style: TextStyle(fontSize: 11.5, color: c.muted),
              ),
            ),
        ],
      ),
    );
  }

  Widget _railButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool selected,
    int badge = 0,
    required VoidCallback onTap,
  }) {
    final c = context.ytColors;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: extended ? 10 : 8,
        vertical: 2,
      ),
      child: Material(
        color: selected ? c.accent.withValues(alpha: 0.14) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: extended ? 12 : 8,
              vertical: 10,
            ),
            child: Row(
              mainAxisAlignment:
                  extended ? MainAxisAlignment.start : MainAxisAlignment.center,
              children: [
                Badge(
                  isLabelVisible: badge > 0,
                  backgroundColor: c.accent,
                  textColor: c.accentForeground,
                  label: Text('$badge'),
                  child: Icon(
                    icon,
                    size: 21,
                    color: selected ? c.ink : c.ink.withValues(alpha: 0.78),
                  ),
                ),
                if (extended) ...[
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w600,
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
    );
  }
}
