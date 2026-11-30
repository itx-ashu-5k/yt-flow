import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../models/media_analysis.dart';
import '../../providers/analyzer_provider.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/playlist_sheet.dart';
import '../audio/audio_screen.dart';
import '../downloads/downloads_screen.dart';
import '../home/home_screen.dart';
import '../settings/settings_screen.dart';
import '../video/video_screen.dart';

/// Root 5-tab navigation shell with clipboard detection, share intents, and lifecycle hooks.
class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell>
    with WidgetsBindingObserver {
  StreamSubscription<String>? _shareSub;
  String? _shownPlaylistUrl;

  static const _tabs = [
    HomeScreen(),
    VideoScreen(),
    AudioScreen(),
    DownloadsScreen(),
    SettingsScreen(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initShareAndClipboard();
  }

  Future<void> _initShareAndClipboard() async {
    try {
      final initialShared = await NativeBridge.instance.getInitialSharedUrl();
      if (initialShared != null && initialShared.isNotEmpty) {
        _handleIncomingSharedUrl(initialShared);
      } else {
        await _checkClipboardForUrl();
      }
      _shareSub = NativeBridge.instance.sharedUrlEvents().listen(
        _handleIncomingSharedUrl,
      );
    } catch (_) {
      // Ignore in widget tests where platform channel isn't mounted
    }
  }

  void _handleIncomingSharedUrl(String url) {
    if (!mounted) return;
    ref.read(navigationTabProvider.notifier).selectTab(0);
    ref.read(analyzerProvider.notifier).analyze(url);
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
      // Ignore clipboard access denial in background
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboardForUrl();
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
    _shareSub?.cancel();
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
      bottomNavigationBar: NavigationBar(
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
          const NavigationDestination(
            icon: Icon(Icons.videocam_outlined),
            selectedIcon: Icon(Icons.videocam_rounded),
            label: 'Video',
          ),
          const NavigationDestination(
            icon: Icon(Icons.music_note_outlined),
            selectedIcon: Icon(Icons.music_note_rounded),
            label: 'Audio',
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
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
