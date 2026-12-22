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
import '../bookmarks/bookmarks_screen.dart';
import '../downloads/downloads_screen.dart';
import '../history/history_screen.dart';
import '../home/home_screen.dart';
import '../search/search_screen.dart';
import '../settings/pro_upgrade_screen.dart';
import '../settings/referral_screen.dart';
import '../settings/settings_screen.dart';
import '../vault/private_folder_screen.dart';

/// Root NewPipe-inspired 4-Tab Top Navigation Shell with Left Navigation Drawer
/// (`☰`), dedicated Search screen (`🔍`), Downloads, Files, Bookmarks & Private Vault.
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
    BookmarksScreen(),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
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
    // Load NewPipe Trending feed cleanly in background when idle
    final analyzer = ref.read(analyzerProvider);
    if (analyzer.kioskResults.isEmpty &&
        !analyzer.isKioskLoading &&
        analyzer.searchResults.isEmpty &&
        analyzer.activeVideo == null) {
      unawaited(ref.read(analyzerProvider.notifier).loadKioskFeed('trending'));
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

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const SettingsScreen(showAppBar: true),
      ),
    );
  }

  void _selectTabWithReset(int idx) {
    final prevIndex = ref.read(navigationTabProvider);
    ref.read(navigationTabProvider.notifier).selectTab(idx);
    if (_tabController.index != idx) {
      _tabController.animateTo(idx);
    }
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

  String _appBarTitle(int tabIndex, AnalyzerState analyzer) {
    return switch (tabIndex) {
      0 => analyzer.activeVideo != null
          ? analyzer.activeVideo!.uploader
          : (analyzer.searchResults.isNotEmpty
              ? 'Results: ${analyzer.searchQuery ?? ''}'
              : analyzer.activeKioskTitle),
      1 => 'Downloads',
      2 => 'History & Files',
      3 => 'Bookmarked Playlists',
      _ => AppConstants.appName,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final tabIndex = ref.watch(navigationTabProvider);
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
      if (_tabController.index != next) {
        _tabController.animateTo(next);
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
                        _DesktopNewPipeRail(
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
                          onOpenPrivateFolder: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const PrivateFolderScreen(),
                              ),
                            );
                          },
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
                              _DesktopRedTopBar(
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
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const PrivateFolderScreen(),
                      ),
                    );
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
                      const Tab(icon: Icon(Icons.ondemand_video_outlined)),
                      Tab(
                        icon: Badge(
                          isLabelVisible: activeCount > 0,
                          backgroundColor: Colors.white,
                          textColor: c.heroBackground,
                          label: Text('$activeCount'),
                          child: const Icon(Icons.download_rounded),
                        ),
                      ),
                      const Tab(icon: Icon(Icons.video_library_outlined)),
                      const Tab(icon: Icon(Icons.bookmark_rounded)),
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

class _DesktopRedTopBar extends ConsumerWidget {
  final AnalyzerState analyzer;
  final List<String> searchHistory;
  final bool isWindowsDesktop;
  final bool isDark;
  final bool isPro;
  final VoidCallback onToggleTheme;
  final VoidCallback onOpenPro;

  const _DesktopRedTopBar({
    required this.analyzer,
    required this.searchHistory,
    required this.isWindowsDesktop,
    required this.isDark,
    required this.isPro,
    required this.onToggleTheme,
    required this.onOpenPro,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.ytColors;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      decoration: BoxDecoration(
        color: c.heroBackground,
        border: Border(bottom: BorderSide(color: c.heroBorder, width: 1)),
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
              icon: const Icon(Icons.folder_open_rounded, color: Colors.white),
            ),
          IconButton(
            tooltip: 'Toggle theme',
            onPressed: onToggleTheme,
            icon: Icon(
              isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onOpenPro,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: isPro ? 0.24 : 0.14),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.3),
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
                    color: Colors.white,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    isPro ? 'PRO' : 'Get Pro',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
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

class _DesktopNewPipeRail extends StatelessWidget {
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

  const _DesktopNewPipeRail({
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
      (icon: Icons.ondemand_video_outlined, label: 'Trending', idx: 0, badge: 0),
      (icon: Icons.download_rounded, label: 'Downloads', idx: 1, badge: activeDownloadCount),
      (icon: Icons.video_library_outlined, label: 'History & Files', idx: 2, badge: 0),
      (icon: Icons.bookmark_rounded, label: 'Bookmarks', idx: 3, badge: 0),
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
            color: c.heroBackground,
            padding: EdgeInsets.symmetric(horizontal: extended ? 12 : 8),
            child: Row(
              mainAxisAlignment:
                  extended ? MainAxisAlignment.start : MainAxisAlignment.center,
              children: [
                if (canToggleExpand)
                  IconButton(
                    tooltip: extended ? 'Collapse sidebar' : 'Expand sidebar',
                    onPressed: onToggleExpand,
                    icon: const Icon(Icons.menu_rounded, color: Colors.white),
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
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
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
              selected: selectedIndex == item.idx,
              badge: item.badge,
              onTap: () => onSelectTab(item.idx),
            ),
          if (extended) ...[
            const Divider(height: 16),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 16, 4),
              child: Text(
                'KIOSKS',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: c.muted,
                ),
              ),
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
              icon: Icons.podcasts_rounded,
              label: 'Podcasts',
              selected: selectedIndex == 0 && activeKioskId == 'podcasts',
              onTap: () => onSelectKiosk('podcasts'),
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
                  textColor: Colors.white,
                  label: Text('$badge'),
                  child: Icon(
                    icon,
                    size: 21,
                    color: selected ? c.accent : c.ink.withValues(alpha: 0.8),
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
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? c.accent : c.ink,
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
