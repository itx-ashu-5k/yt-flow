import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/download_item.dart';
import '../../models/media_analysis.dart';
import '../../providers/analyzer_provider.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/library_collections_provider.dart';
import '../../providers/media_player_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/private_vault_provider.dart';
import '../../providers/pro_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/cached_media_thumb.dart';
import '../../widgets/delete_download_dialog.dart';
import '../../widgets/download_started_popup.dart';
import '../../widgets/duplicate_dialog.dart';
import '../../widgets/image_preview_dialog.dart';
import '../../widgets/private_download_toggle.dart';
import '../../widgets/vault_pin_dialogs.dart';
import '../search/search_screen.dart';
import '../settings/pro_upgrade_screen.dart';

enum _HomeFeedFilter { all, videos, music, photos }

enum _SearchTypeFilter { all, videos, playlists, channels }

/// Tab 1: Complete YouTube-style Home dashboard (Mobile App & Desktop PC)
/// with sticky YouTube search masthead, filter chips, 16:9 Watch analyzer, and responsive feed grids.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final ScrollController _scrollController = ScrollController();
  String? _lastVideoUrl;
  String _selectedKind = 'video';
  int _selectedResolution = 720;
  String _selectedVideoFormat = 'MP4';
  String _selectedAudioFormat = 'MP3';
  int _selectedAudioBitrateKbps = 192;
  String _selectedAudioTrackKey = '';
  final Set<int> _selectedSlideIndices = {};
  bool _saveToPrivateFolder = false;
  _HomeFeedFilter _feedFilter = _HomeFeedFilter.all;
  _SearchTypeFilter _searchFilter = _SearchTypeFilter.all;
  String? _quickDownloadingUrl;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _resetHomeToCleanFeed() {
    _lastVideoUrl = null;
    ref.read(analyzerProvider.notifier).resetToHome();
    setState(() {
      _feedFilter = _HomeFeedFilter.all;
      _searchFilter = _SearchTypeFilter.all;
    });
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _quickDownloadEntry(
    MediaListEntry entry, {
    required String kind,
  }) async {
    if (_quickDownloadingUrl == entry.url) return;
    setState(() => _quickDownloadingUrl = entry.url);
    try {
      final raw = await NativeBridge.instance.analyzeInput(entry.url);
      if (raw['kind'] != 'video') {
        if (mounted) {
          _lastVideoUrl = null;
          await ref.read(analyzerProvider.notifier).analyze(entry.url);
        }
        return;
      }
      final video = AnalyzedVideo.fromMap(raw);
      final s = ref.read(settingsProvider);
      final isPro = ref.read(proProvider).isPro;

      if (kind == 'audio' && video.audioOptions.isNotEmpty) {
        final fmtMatch = video.audioOptions.where(
          (a) => a.format.toUpperCase() == s.defaultAudioFormat.toUpperCase(),
        );
        final pool =
            fmtMatch.isNotEmpty ? fmtMatch.toList() : video.audioOptions;
        final opt = pool.firstWhere(
          (a) => a.bitrateKbps == s.defaultAudioBitrateKbps,
          orElse: () => pool.first,
        );
        await ref.read(downloadsProvider.notifier).enqueueAudio(video, opt);
      } else if (video.videoOptions.isNotEmpty) {
        final targetRes = (!isPro && s.defaultVideoResolution >= 1440)
            ? 1080
            : s.defaultVideoResolution;
        final eligible =
            video.videoOptions.where((v) => isPro || v.resolution <= 1080).toList();
        final pool = eligible.isNotEmpty ? eligible : video.videoOptions;
        final atOrUnder = pool.where((v) => v.resolution <= targetRes).toList();
        final chosenPool = atOrUnder.isNotEmpty ? atOrUnder : pool;
        final opt = chosenPool.firstWhere(
          (v) => v.format.toUpperCase() == s.defaultVideoFormat.toUpperCase(),
          orElse: () => chosenPool.first,
        );
        await ref.read(downloadsProvider.notifier).enqueueVideo(video, opt);
      } else {
        if (mounted) {
          await ref.read(analyzerProvider.notifier).analyze(entry.url);
        }
        return;
      }

      if (mounted) {
        showDownloadStartedPopup(
          context,
          title: video.title,
          isPrivate: false,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              Formatters.extractErrorMessage(e, 'Quick download failed'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _quickDownloadingUrl = null);
      }
    }
  }

  void _syncDefaults(AnalyzedVideo video) {
    if (_lastVideoUrl == video.url) return;
    _lastVideoUrl = video.url;
    _selectedKind = 'video';
    _saveToPrivateFolder = false;
    _selectedSlideIndices
      ..clear()
      ..addAll(List.generate(video.postItems.length, (i) => i));
    final s = ref.read(settingsProvider);
    _selectedAudioTrackKey = video.defaultAudioTrack?.trackKey ?? '';

    if (video.videoOptions.isNotEmpty) {
      final isPro = ref.read(proProvider).isPro;
      final desiredRes = (!isPro && s.defaultVideoResolution >= 1440)
          ? 1080
          : s.defaultVideoResolution;
      final availRes = video.videoOptions.map((e) => e.resolution).toSet();
      final freeRes = availRes.where((r) => isPro || r <= 1080).toSet();
      final targetPool = freeRes.isNotEmpty ? freeRes : availRes;
      if (targetPool.contains(desiredRes)) {
        _selectedResolution = desiredRes;
      } else {
        final sorted = targetPool.toList()..sort();
        final lower = sorted.where((r) => r <= desiredRes).toList();
        _selectedResolution = lower.isNotEmpty ? lower.last : sorted.last;
      }
      _selectedVideoFormat = _pickBestVideoFormat(
        video,
        _selectedResolution,
        prefer: s.defaultVideoFormat,
      );
    }

    if (video.audioOptions.isNotEmpty) {
      final availFmts = video.audioOptions.map((e) => e.format).toSet();
      _selectedAudioFormat = availFmts.contains(s.defaultAudioFormat)
          ? s.defaultAudioFormat
          : video.audioOptions.first.format;
      _selectedAudioBitrateKbps = _pickBestAudioBitrate(
        video,
        _selectedAudioFormat,
        preferKbps: s.defaultAudioBitrateKbps,
      );
    }
  }

  String _pickBestVideoFormat(
    AnalyzedVideo video,
    int resolution, {
    String? prefer,
  }) {
    final opts =
        video.videoOptions.where((v) => v.resolution == resolution).toList();
    if (opts.isEmpty) return 'MP4';
    if (resolution <= 1080) {
      if (prefer != null &&
          opts.any((v) => v.format.toUpperCase() == prefer.toUpperCase())) {
        return opts
            .firstWhere((v) => v.format.toUpperCase() == prefer.toUpperCase())
            .format;
      }
      if (opts.any((v) => v.format == 'MP4')) return 'MP4';
    } else {
      if (opts.any((v) => v.format == 'MP4')) return 'MP4';
      if (opts.any((v) => v.format == 'WebM')) return 'WebM';
    }
    return opts.first.format;
  }

  int _pickBestAudioBitrate(
    AnalyzedVideo video,
    String format, {
    int? preferKbps,
  }) {
    final opts = video.audioOptions.where((a) => a.format == format).toList();
    if (opts.isEmpty) return 192;
    if (preferKbps != null && opts.any((a) => a.bitrateKbps == preferKbps)) {
      return preferKbps;
    }
    return opts.first.bitrateKbps;
  }

  VideoStreamOption? _currentVideoOption(AnalyzedVideo video) {
    final exact = video.videoOptions.where(
      (v) =>
          v.resolution == _selectedResolution &&
          v.format == _selectedVideoFormat,
    );
    if (exact.isNotEmpty) return exact.first;
    final atRes =
        video.videoOptions.where((v) => v.resolution == _selectedResolution);
    if (atRes.isNotEmpty) return atRes.first;
    return video.videoOptions.isNotEmpty ? video.videoOptions.first : null;
  }

  AudioStreamOption? _currentAudioOption(AnalyzedVideo video) {
    final exact = video.audioOptions.where(
      (a) =>
          a.format == _selectedAudioFormat &&
          a.bitrateKbps == _selectedAudioBitrateKbps,
    );
    if (exact.isNotEmpty) return exact.first;
    final byFmt =
        video.audioOptions.where((a) => a.format == _selectedAudioFormat);
    if (byFmt.isNotEmpty) return byFmt.first;
    return video.audioOptions.isNotEmpty ? video.audioOptions.first : null;
  }

  AudioTrackOption? _currentAudioTrack(AnalyzedVideo video) {
    if (video.audioTracks.isEmpty) return null;
    for (final t in video.audioTracks) {
      if (t.trackKey == _selectedAudioTrackKey) return t;
    }
    return video.defaultAudioTrack;
  }

  void _openProUpgrade() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ProUpgradeScreen()),
    );
  }

  Future<void> _startDownload(AnalyzedVideo video) async {
    final isPro = ref.read(proProvider).isPro;
    final isPrivate =
        _saveToPrivateFolder && ref.read(privateVaultProvider).hasPin;
    final track = video.audioTracks.length > 1 ? _currentAudioTrack(video) : null;
    if (!isPro && track != null && !track.isOriginal) {
      _openProUpgrade();
      return;
    }
    final trackSuffix =
        (track != null && !track.isOriginal) ? ' • ${track.label}' : '';

    if (_selectedKind == 'video') {
      final opt = _currentVideoOption(video);
      if (opt == null) return;
      if (!isPro && opt.resolution >= 1440) {
        _openProUpgrade();
        return;
      }
      final proceed = await confirmDuplicateIfAny(
        context,
        ref,
        pageUrl: video.url,
        mediaKind: 'video',
        qualityLabel: '${opt.qualityLabel}$trackSuffix',
        format: opt.format,
        isPrivate: isPrivate,
      );
      if (!proceed || !mounted) return;
      await ref
          .read(downloadsProvider.notifier)
          .enqueueVideo(video, opt, audioTrack: track, isPrivate: isPrivate);
    } else {
      final opt = _currentAudioOption(video);
      if (opt == null) return;
      final proceed = await confirmDuplicateIfAny(
        context,
        ref,
        pageUrl: video.url,
        mediaKind: 'audio',
        qualityLabel: '${opt.qualityLabel}$trackSuffix',
        format: opt.format,
        isPrivate: isPrivate,
      );
      if (!proceed || !mounted) return;
      await ref
          .read(downloadsProvider.notifier)
          .enqueueAudio(video, opt, audioTrack: track, isPrivate: isPrivate);
    }
    if (mounted) {
      showDownloadStartedPopup(
        context,
        title: video.title,
        isPrivate: isPrivate,
      );
    }
  }

  Future<void> _openSavedItem(DownloadItem item) async {
    if (item.isImage) {
      await showDownloadedImagePreview(context, ref, item);
      return;
    }
    final completedAll = ref
        .read(downloadsProvider)
        .where((d) => !d.isPrivate && d.status == DownloadStatus.completed)
        .toList();
    final ok = await ref
        .read(mediaPlayerProvider.notifier)
        .openItem(item, completedAll);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not play file. It may have been moved or deleted.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(homeResetTickProvider, (_, _) {
      if (!mounted) return;
      _lastVideoUrl = null;
      setState(() {
        _feedFilter = _HomeFeedFilter.all;
        _searchFilter = _SearchTypeFilter.all;
      });
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });

    final analyzer = ref.watch(analyzerProvider);
    final isWindowsDesktop =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final downloads = ref.watch(downloadsProvider);
    final allCompleted = downloads
        .where((d) => !d.isPrivate && d.status == DownloadStatus.completed)
        .toList();
    final filteredFeed = allCompleted.where((d) {
      return switch (_feedFilter) {
        _HomeFeedFilter.all => true,
        _HomeFeedFilter.videos => d.mediaKind == 'video',
        _HomeFeedFilter.music => d.mediaKind == 'audio',
        _HomeFeedFilter.photos => d.mediaKind == 'image',
      };
    }).take(12).toList();

    if (analyzer.activeVideo != null) {
      _syncDefaults(analyzer.activeVideo!);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900 ||
            (isWindowsDesktop && constraints.maxWidth >= 700);
        final horizontalPad = wide ? 24.0 : 12.0;

        return CustomScrollView(
          controller: _scrollController,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                horizontalPad,
                10,
                horizontalPad,
                28,
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  if (analyzer.clipboardCandidate != null &&
                      analyzer.clipboardCandidate!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Card(
                        child: ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.content_paste_go_rounded,
                            color: context.ytColors.accent,
                          ),
                          title: const Text(
                            'Copied link detected — tap to fetch streams',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            analyzer.clipboardCandidate!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () => ref
                                .read(analyzerProvider.notifier)
                                .dismissClipboardCandidate(),
                          ),
                          onTap: () {
                            _lastVideoUrl = null;
                            ref
                                .read(analyzerProvider.notifier)
                                .analyze(analyzer.clipboardCandidate!);
                          },
                        ),
                      ),
                    ),
                  if (analyzer.errorMessage != null &&
                      analyzer.errorMessage!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                color: context.ytColors.danger,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  analyzer.errorMessage!,
                                  style: TextStyle(
                                    color: context.ytColors.danger,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (!wide &&
                      analyzer.activeVideo == null &&
                      analyzer.searchResults.isEmpty)
                    _buildQuickPasteRow(context),
                  if (analyzer.isLoading) ...[
                    const SizedBox(height: 12),
                    _buildLoadingSkeleton(context, wide: wide),
                  ] else if (analyzer.searchResults.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildSearchResults(
                      context,
                      analyzer,
                      maxWidth: constraints.maxWidth,
                    ),
                  ] else if (analyzer.activeVideo != null) ...[
                    const SizedBox(height: 6),
                    _buildYouTubeWatchView(
                      context,
                      analyzer.activeVideo!,
                      maxWidth: constraints.maxWidth,
                    ),
                  ] else ...[
                    _buildKioskAndLibrarySection(
                      context,
                      analyzer: analyzer,
                      filteredFeed: filteredFeed,
                      totalSavedCount: allCompleted.length,
                      maxWidth: constraints.maxWidth,
                    ),
                  ],
                ]),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildQuickPasteRow(BuildContext context) {
    final c = context.ytColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const NewPipeSearchScreen(),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: c.softSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.cardBorder),
                ),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: c.muted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Search YouTube or paste IG / FB / YT link...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: c.muted),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: 'Paste Link & Analyze',
            onPressed: () async {
              try {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                final text = data?.text?.trim() ?? '';
                if (text.isNotEmpty) {
                  _lastVideoUrl = null;
                  await ref.read(analyzerProvider.notifier).analyze(text);
                } else if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Clipboard is empty — tap Search bar'),
                    ),
                  );
                }
              } catch (_) {}
            },
            icon: const Icon(Icons.content_paste_rounded, size: 19),
          ),
        ],
      ),
    );
  }

  Widget _buildKioskAndLibrarySection(
    BuildContext context, {
    required AnalyzerState analyzer,
    required List<DownloadItem> filteredFeed,
    required int totalSavedCount,
    required double maxWidth,
  }) {
    final c = context.ytColors;
    const kioskChips = [
      ('trending', 'Trending'),
      ('music', 'Music'),
      ('gaming', 'Gaming'),
      ('movies', 'Movies'),
      ('podcasts', 'Podcasts'),
      ('live', 'Live'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (int i = 0; i < kioskChips.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(kioskChips[i].$2),
                  selected: analyzer.activeKioskId == kioskChips[i].$1,
                  showCheckmark: false,
                  onSelected: (_) => ref
                      .read(analyzerProvider.notifier)
                      .loadKioskFeed(kioskChips[i].$1),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (analyzer.isKioskLoading && analyzer.kioskResults.isEmpty)
          _buildLoadingSkeleton(context, wide: maxWidth >= 760)
        else if (analyzer.kioskResults.isNotEmpty) ...[
          _buildNewPipeEntryList(
            context,
            entries: analyzer.kioskResults,
            maxWidth: maxWidth,
          ),
          const SizedBox(height: 18),
        ] else if (analyzer.kioskError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Offline or feed unavailable — tap Retry to load Trending.',
                    style: TextStyle(fontSize: 12.5, color: c.muted),
                  ),
                ),
                TextButton(
                  onPressed: () => ref
                      .read(analyzerProvider.notifier)
                      .loadKioskFeed(analyzer.activeKioskId),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        _buildCategoryChipsBar(context),
        const SizedBox(height: 12),
        _buildYouTubeHomeFeed(
          context,
          filteredFeed,
          totalSavedCount: totalSavedCount,
          maxWidth: maxWidth,
        ),
      ],
    );
  }

  Widget _buildCategoryChipsBar(BuildContext context) {
    const items = [
      (filter: _HomeFeedFilter.all, label: 'All'),
      (filter: _HomeFeedFilter.videos, label: 'Videos'),
      (filter: _HomeFeedFilter.music, label: 'Music'),
      (filter: _HomeFeedFilter.photos, label: 'Photos'),
    ];

    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (int idx = 0; idx < items.length; idx++) ...[
            if (idx > 0) const SizedBox(width: 8),
            ChoiceChip(
              label: Text(items[idx].label),
              selected: _feedFilter == items[idx].filter,
              showCheckmark: false,
              onSelected: (_) => setState(() => _feedFilter = items[idx].filter),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSearchResults(
    BuildContext context,
    AnalyzerState analyzer, {
    double maxWidth = 600,
  }) {
    final c = context.ytColors;
    final filteredResults = analyzer.searchResults.where((e) {
      return switch (_searchFilter) {
        _SearchTypeFilter.all => true,
        _SearchTypeFilter.videos => e.itemType == 'video',
        _SearchTypeFilter.playlists => e.itemType == 'playlist',
        _SearchTypeFilter.channels => e.itemType == 'channel',
      };
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back to Trending',
              onPressed: _resetHomeToCleanFeed,
              icon: const Icon(Icons.arrow_back_rounded, size: 20),
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                analyzer.searchQuery == 'Trending Now'
                    ? 'Trending on YouTube'
                    : 'Results for "${analyzer.searchQuery ?? ''}"',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ),
            TextButton(
              onPressed: _resetHomeToCleanFeed,
              child: const Text('Clear'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final t in const [
                (_SearchTypeFilter.all, 'All'),
                (_SearchTypeFilter.videos, 'Videos'),
                (_SearchTypeFilter.playlists, 'Playlists'),
                (_SearchTypeFilter.channels, 'Channels'),
              ]) ...[
                ChoiceChip(
                  label: Text(t.$2),
                  selected: _searchFilter == t.$1,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _searchFilter = t.$1),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (filteredResults.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(
              'No matching ${_searchFilter.name} results in this search.',
              style: TextStyle(color: c.muted),
            ),
          )
        else
          _buildNewPipeEntryList(
            context,
            entries: filteredResults,
            maxWidth: maxWidth,
          ),
      ],
    );
  }

  /// Renders MediaListEntry items in authentic NewPipe compact horizontal rows
  /// on mobile and responsive multi-column cards on wide Desktop screens.
  Widget _buildNewPipeEntryList(
    BuildContext context, {
    required List<MediaListEntry> entries,
    required double maxWidth,
  }) {
    final c = context.ytColors;
    final s = ref.read(settingsProvider);
    final cols = maxWidth >= 1360
        ? 4
        : (maxWidth >= 1040 ? 3 : (maxWidth >= 700 ? 2 : 1));

    Widget buildEntryRowOrCard(MediaListEntry entry) {
      final badgeText = switch (entry.itemType) {
        'channel' => 'Channel',
        'playlist' => '${entry.streamCount} videos',
        _ => Formatters.duration(entry.durationSeconds),
      };
      final metaText = switch (entry.itemType) {
        'channel' => '${entry.uploader} • Channel',
        'playlist' => '${entry.uploader} • Playlist',
        _ => entry.viewCount > 0
            ? '${entry.uploader} • ${Formatters.views(entry.viewCount)}'
            : entry.uploader,
      };
      final isQuickBusy = _quickDownloadingUrl == entry.url;

      final actionBtn = isQuickBusy
          ? const Padding(
              padding: EdgeInsets.all(8),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : (entry.itemType == 'video'
              ? PopupMenuButton<String>(
                  tooltip: 'Quick Download or Choose Quality',
                  onSelected: (val) {
                    if (val == 'quick_video') {
                      _quickDownloadEntry(entry, kind: 'video');
                    } else if (val == 'quick_audio') {
                      _quickDownloadEntry(entry, kind: 'audio');
                    } else {
                      _lastVideoUrl = null;
                      ref.read(analyzerProvider.notifier).analyze(entry.url);
                    }
                  },
                  icon: Icon(
                    Icons.more_vert_rounded,
                    size: 20,
                    color: c.muted,
                  ),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'quick_video',
                      child: Text(
                        'Quick Video (${s.defaultVideoResolution}p ${s.defaultVideoFormat})',
                      ),
                    ),
                    PopupMenuItem(
                      value: 'quick_audio',
                      child: Text(
                        'Quick Audio (${s.defaultAudioBitrateKbps}k ${s.defaultAudioFormat})',
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'choose',
                      child: Text('Open Quality Picker'),
                    ),
                  ],
                )
              : IconButton(
                  tooltip: 'Open ${entry.itemType}',
                  onPressed: () {
                    _lastVideoUrl = null;
                    ref.read(analyzerProvider.notifier).analyze(entry.url);
                  },
                  icon: Icon(
                    Icons.chevron_right_rounded,
                    size: 22,
                    color: c.muted,
                  ),
                  visualDensity: VisualDensity.compact,
                ));

      if (cols == 1) {
        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            _lastVideoUrl = null;
            ref.read(analyzerProvider.notifier).analyze(entry.url);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 142,
                    height: 80,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Container(
                          color: c.softSurface,
                          child: CachedMediaThumb(
                            networkUrl: entry.thumbnailUrl,
                            fallbackBuilder: (_) => Icon(
                              entry.itemType == 'channel'
                                  ? Icons.account_circle_outlined
                                  : Icons.play_circle_outline,
                              size: 32,
                              color: c.muted,
                            ),
                          ),
                        ),
                        if (badgeText.isNotEmpty)
                          Positioned(
                            right: 5,
                            bottom: 5,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                badgeText,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        entry.uploader,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.muted),
                      ),
                      if (metaText != entry.uploader) ...[
                        const SizedBox(height: 2),
                        Text(
                          metaText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: c.muted),
                        ),
                      ],
                    ],
                  ),
                ),
                actionBtn,
              ],
            ),
          ),
        );
      }

      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          _lastVideoUrl = null;
          ref.read(analyzerProvider.notifier).analyze(entry.url);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      color: c.softSurface,
                      child: CachedMediaThumb(
                        networkUrl: entry.thumbnailUrl,
                        fallbackBuilder: (_) => Icon(
                          entry.itemType == 'channel'
                              ? Icons.account_circle_outlined
                              : Icons.play_circle_outline,
                          size: 40,
                          color: c.muted,
                        ),
                      ),
                    ),
                    if (badgeText.isNotEmpty)
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.84),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            badgeText,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 0, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          metaText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  actionBtn,
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (cols > 1) {
      return LayoutBuilder(
        builder: (context, gridConstraints) {
          const spacing = 16.0;
          final itemWidth =
              (gridConstraints.maxWidth - spacing * (cols - 1)) / cols;
          return Wrap(
            spacing: spacing,
            runSpacing: 18,
            children: [
              for (final entry in entries)
                SizedBox(width: itemWidth, child: buildEntryRowOrCard(entry)),
            ],
          );
        },
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: entries.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (_, idx) => buildEntryRowOrCard(entries[idx]),
    );
  }

  Future<void> _downloadCarouselSlides(
    AnalyzedVideo post,
    List<PostMediaItem> slides,
  ) async {
    if (slides.isEmpty) return;
    final isPrivate =
        _saveToPrivateFolder && ref.read(privateVaultProvider).hasPin;
    final notifier = ref.read(downloadsProvider.notifier);
    if (slides.length == 1 && post.postItems.length == 1) {
      final only = slides.first;
      final proceed = await confirmDuplicateIfAny(
        context,
        ref,
        pageUrl: post.url,
        mediaKind: only.mediaKind,
        qualityLabel: only.qualityLabel,
        format: only.format,
        isPrivate: isPrivate,
      );
      if (!proceed || !mounted) return;
    }

    final count = await notifier.enqueuePostBatch(
      post: post,
      items: slides,
      isPrivate: isPrivate,
    );
    if (!mounted) return;
    if (count > 0) {
      showDownloadStartedPopup(
        context,
        title: count == 1 ? post.title : '$count items from ${post.title}',
        isPrivate: isPrivate,
        count: count,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selected items are already downloaded or queued'),
        ),
      );
    }
  }

  /// YouTube Watch-Page Experience: Full 16:9 Stage + Channel Info + Download Panel
  /// (2-column YouTube Watch split on Desktop Windows, stacked 16:9 on Mobile).
  Widget _buildYouTubeWatchView(
    BuildContext context,
    AnalyzedVideo video, {
    required double maxWidth,
  }) {
    final c = context.ytColors;
    final isPro = ref.watch(proProvider).isPro;
    final isDesktopWatch = maxWidth >= 880;
    final isPhotoOrCarousel = video.isPhotoOnly || video.isCarousel;

    final availableResolutions =
        video.videoOptions.map((v) => v.resolution).toSet();
    final resolutionChips = video.isSocialMedia
        ? (availableResolutions.toList()..sort())
        : (({...AppConstants.standardVideoResolutions, ...availableResolutions})
            .toList()
          ..sort());
    final formatsAtRes = video.videoOptions
        .where((v) => v.resolution == _selectedResolution)
        .map((v) => v.format)
        .toSet();
    final selectedVideoOpt = _currentVideoOption(video);

    final availableAudioFormats =
        video.audioOptions.map((a) => a.format).toSet();
    final audioOptionsForFmt = video.audioOptions
        .where((a) => a.format == _selectedAudioFormat)
        .toList();
    final selectedAudioOpt = _currentAudioOption(video);
    final selectedTrack =
        video.audioTracks.length > 1 ? _currentAudioTrack(video) : null;
    final trackSuffix = (selectedTrack != null && !selectedTrack.isOriginal)
        ? ' • ${selectedTrack.label}'
        : '';
    final avatarChar = video.uploader.trim().isNotEmpty
        ? video.uploader.trim()[0].toUpperCase()
        : 'Y';

    final heroStage = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Container(
                  color: c.softSurface,
                  child: CachedMediaThumb(
                    networkUrl: video.thumbnailUrl,
                    fallbackBuilder: (_) => Icon(
                      isPhotoOrCarousel
                          ? Icons.photo_library_rounded
                          : Icons.movie_rounded,
                      size: 48,
                      color: c.muted,
                    ),
                  ),
                ),
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      Formatters.platformLabel(
                        video.platform,
                        video.mediaSubType,
                      ),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                if (video.durationSeconds > 0)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.84),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        Formatters.duration(video.durationSeconds),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          video.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: c.ink,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            CircleAvatar(
              radius: 17,
              backgroundColor: c.softSurface,
              child: Text(
                avatarChar,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: c.ink,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.uploader,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  if (video.viewCount > 0)
                    Text(
                      Formatters.views(video.viewCount),
                      style: TextStyle(fontSize: 12, color: c.muted),
                    ),
                ],
              ),
            ),
            Consumer(
              builder: (context, ref, _) {
                final savedList = ref.watch(libraryCollectionsProvider);
                final isSaved = savedList.any((e) => e.url == video.url);
                return IconButton(
                  tooltip: isSaved ? 'Bookmarked' : 'Bookmark Link',
                  onPressed: () async {
                    final added = await ref
                        .read(libraryCollectionsProvider.notifier)
                        .toggleItem(
                          url: video.url,
                          kind: 'playlist',
                          title: video.title,
                          uploader: video.uploader,
                          thumbnailUrl: video.thumbnailUrl,
                          streamCount: 1,
                        );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            added ? 'Saved to Bookmarks' : 'Removed from Bookmarks',
                          ),
                        ),
                      );
                    }
                  },
                  icon: Icon(
                    isSaved
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                    color: isSaved ? c.accent : c.muted,
                  ),
                );
              },
            ),
            TextButton.icon(
              onPressed: _resetHomeToCleanFeed,
              icon: const Icon(Icons.arrow_back_rounded, size: 17),
              label: const Text('Feed'),
            ),
          ],
        ),
      ],
    );

    final optionsPanel = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (video.isPhotoOnly) ...[
              _buildSinglePhotoSection(context, video, video.postItems.first),
            ] else if (video.isCarousel) ...[
              _buildCarouselSection(context, video),
            ] else ...[
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'video',
                    icon: Icon(Icons.videocam_rounded, size: 18),
                    label: Text('Video'),
                  ),
                  ButtonSegment(
                    value: 'audio',
                    icon: Icon(Icons.music_note_rounded, size: 18),
                    label: Text('Audio'),
                  ),
                ],
                selected: {_selectedKind},
                onSelectionChanged: (set) {
                  setState(() => _selectedKind = set.first);
                },
              ),
              if (video.audioTracks.length > 1) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Icon(Icons.translate_rounded, size: 15, color: c.ink),
                    const SizedBox(width: 6),
                    Text(
                      'Audio Language',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: video.audioTracks.map((track) {
                    final selected = selectedTrack?.trackKey == track.trackKey;
                    final locked = !isPro && !track.isOriginal;
                    return ChoiceChip(
                      label: Text(locked ? '${track.label} 🔒' : track.label),
                      selected: selected,
                      onSelected: (_) {
                        if (locked) {
                          _openProUpgrade();
                          return;
                        }
                        setState(() => _selectedAudioTrackKey = track.trackKey);
                      },
                    );
                  }).toList(),
                ),
              ],
              const SizedBox(height: 14),
              if (_selectedKind == 'video') ...[
                Text(
                  'Video Quality',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: resolutionChips.map((res) {
                    final available = availableResolutions.contains(res);
                    final selected = available && _selectedResolution == res;
                    final locked =
                        available && !video.isSocialMedia && !isPro && res >= 1440;
                    final baseLabel = Formatters.resolutionLabel(res);
                    return ChoiceChip(
                      label: Text(locked ? '$baseLabel 🔒' : baseLabel),
                      selected: selected,
                      onSelected: available
                          ? (_) {
                              if (locked) {
                                _openProUpgrade();
                                return;
                              }
                              setState(() {
                                _selectedResolution = res;
                                _selectedVideoFormat =
                                    _pickBestVideoFormat(video, res);
                              });
                            }
                          : null,
                    );
                  }).toList(),
                ),
                if (!video.isSocialMedia || formatsAtRes.length > 1) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Format',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: ['MP4', 'WebM'].map((fmt) {
                      final available = formatsAtRes.contains(fmt);
                      final selected = available && _selectedVideoFormat == fmt;
                      return ChoiceChip(
                        label: Text(
                          fmt == 'WebM' &&
                                  _selectedResolution >= 1440 &&
                                  !formatsAtRes.contains('MP4')
                              ? 'WebM (VP9 High-Res)'
                              : fmt,
                        ),
                        selected: selected,
                        onSelected: available
                            ? (_) => setState(() => _selectedVideoFormat = fmt)
                            : null,
                      );
                    }).toList(),
                  ),
                ],
                if (selectedVideoOpt != null) ...[
                  const SizedBox(height: 12),
                  Builder(builder: (_) {
                    final trackAudioBytes = selectedTrack != null
                        ? selectedTrack
                            .bytesForVideoContainer(selectedVideoOpt.format)
                        : 0;
                    final displayBytes = (selectedTrack != null &&
                            selectedVideoOpt.videoSizeBytes > 0 &&
                            trackAudioBytes > 0)
                        ? selectedVideoOpt.videoSizeBytes + trackAudioBytes
                        : selectedVideoOpt.estimatedBytes;
                    return _StreamSummaryBox(
                      title:
                          '${selectedVideoOpt.qualityLabel}$trackSuffix • ${selectedVideoOpt.format}',
                      subtitle:
                          'Codec: ${selectedVideoOpt.codec.toUpperCase()} • ${selectedVideoOpt.fps} fps${selectedVideoOpt.needsMuxing ? ' • Auto-Muxed' : ''}',
                      sizeText: Formatters.bytes(
                        displayBytes,
                        estimated: selectedVideoOpt.isEstimatedSize,
                      ),
                    );
                  }),
                ],
              ] else ...[
                Text(
                  'Audio Format',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: (video.isSocialMedia &&
                              !availableAudioFormats.contains('M4A') &&
                              !availableAudioFormats.contains('OPUS')
                          ? ['MP3']
                          : ['MP3', 'M4A', 'OPUS'])
                      .map((fmt) {
                    final available = availableAudioFormats.contains(fmt);
                    final selected = available && _selectedAudioFormat == fmt;
                    return ChoiceChip(
                      label: Text(fmt == 'OPUS' ? 'OPUS (WebM)' : fmt),
                      selected: selected,
                      onSelected: available
                          ? (_) {
                              setState(() {
                                _selectedAudioFormat = fmt;
                                _selectedAudioBitrateKbps =
                                    _pickBestAudioBitrate(video, fmt);
                              });
                            }
                          : null,
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Text(
                  'Audio Bitrate',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: audioOptionsForFmt.map((opt) {
                    final selected = selectedAudioOpt == opt;
                    return ChoiceChip(
                      label: Text(opt.qualityLabel),
                      selected: selected,
                      onSelected: (_) => setState(
                        () => _selectedAudioBitrateKbps = opt.bitrateKbps,
                      ),
                    );
                  }).toList(),
                ),
                if (selectedAudioOpt != null) ...[
                  const SizedBox(height: 12),
                  _StreamSummaryBox(
                    title:
                        '${selectedAudioOpt.format} • ${selectedAudioOpt.qualityLabel}$trackSuffix',
                    subtitle: selectedAudioOpt.needsTranscode
                        ? 'Includes ID3 tags & cover art • ${selectedAudioOpt.codec}'
                        : 'Direct native audio • ${selectedAudioOpt.codec.toUpperCase()}',
                    sizeText: Formatters.bytes(
                      selectedAudioOpt.estimatedBytes,
                      estimated: selectedAudioOpt.isEstimatedSize,
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 14),
              PrivateDownloadToggle(
                value: _saveToPrivateFolder,
                onChanged: (v) => setState(() => _saveToPrivateFolder = v),
                margin: const EdgeInsets.only(bottom: 12),
              ),
              FilledButton.icon(
                onPressed: (_selectedKind == 'video'
                        ? selectedVideoOpt == null
                        : selectedAudioOpt == null)
                    ? null
                    : () => _startDownload(video),
                icon: const Icon(Icons.download_rounded, size: 19),
                label: Text(
                  _selectedKind == 'video'
                      ? (selectedVideoOpt == null
                          ? 'Unavailable'
                          : 'Download ${selectedVideoOpt.qualityLabel} (${selectedVideoOpt.format})$trackSuffix')
                      : (selectedAudioOpt == null
                          ? 'Unavailable'
                          : 'Download ${selectedAudioOpt.format} (${selectedAudioOpt.qualityLabel})$trackSuffix'),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    if (isDesktopWatch) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 7, child: heroStage),
          const SizedBox(width: 22),
          Expanded(flex: 5, child: optionsPanel),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heroStage,
        const SizedBox(height: 14),
        optionsPanel,
      ],
    );
  }

  Widget _buildSinglePhotoSection(
    BuildContext context,
    AnalyzedVideo post,
    PostMediaItem photo,
  ) {
    final c = context.ytColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(maxHeight: 220),
            color: c.softSurface,
            child: CachedMediaThumb(
              networkUrl: photo.url,
              fallbackBuilder: (_) => Container(
                height: 110,
                alignment: Alignment.center,
                child: Icon(Icons.photo_rounded, size: 36, color: c.muted),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _StreamSummaryBox(
          title: '${photo.qualityLabel} • ${photo.format}',
          subtitle: 'Saves cleanly into Download/YT Flow/Images',
          sizeText: photo.format,
        ),
        const SizedBox(height: 14),
        PrivateDownloadToggle(
          value: _saveToPrivateFolder,
          onChanged: (v) => setState(() => _saveToPrivateFolder = v),
          margin: const EdgeInsets.only(bottom: 12),
        ),
        FilledButton.icon(
          onPressed: () => _downloadCarouselSlides(post, [photo]),
          icon: const Icon(Icons.download_rounded, size: 19),
          label: Text('Download Photo (${photo.format})'),
        ),
      ],
    );
  }

  Widget _buildCarouselSection(BuildContext context, AnalyzedVideo post) {
    final c = context.ytColors;
    final items = post.postItems;
    final allSelected =
        _selectedSlideIndices.length == items.length && items.isNotEmpty;
    final chosenSlides = items
        .asMap()
        .entries
        .where((e) => _selectedSlideIndices.contains(e.key))
        .map((e) => e.value)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Carousel Post (${_selectedSlideIndices.length}/${items.length} selected)',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            TextButton(
              onPressed: () {
                setState(() {
                  if (allSelected) {
                    _selectedSlideIndices.clear();
                  } else {
                    _selectedSlideIndices
                      ..clear()
                      ..addAll(List.generate(items.length, (i) => i));
                  }
                });
              },
              child: Text(allSelected ? 'Deselect All' : 'Select All'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 138,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, idx) {
              final slide = items[idx];
              final selected = _selectedSlideIndices.contains(idx);
              final thumb =
                  slide.thumbnailUrl.isNotEmpty ? slide.thumbnailUrl : slide.url;
              return InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  setState(() {
                    if (selected) {
                      _selectedSlideIndices.remove(idx);
                    } else {
                      _selectedSlideIndices.add(idx);
                    }
                  });
                },
                child: Container(
                  width: 112,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected ? c.ink : c.cardBorder,
                      width: selected ? 2 : 1,
                    ),
                    color: c.softSurface,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: CachedMediaThumb(
                          networkUrl: thumb,
                          fallbackBuilder: (_) => Icon(
                            slide.isVideo
                                ? Icons.videocam_rounded
                                : Icons.image_rounded,
                            color: c.muted,
                          ),
                        ),
                      ),
                      Positioned(
                        left: 6,
                        top: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '${idx + 1} • ${slide.isVideo ? 'MP4' : slide.format}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 6,
                        bottom: 6,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: selected ? c.ink : Colors.black54,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          child: selected
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 15,
                                  color: Theme.of(context).colorScheme.surface,
                                )
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        PrivateDownloadToggle(
          value: _saveToPrivateFolder,
          onChanged: (v) => setState(() => _saveToPrivateFolder = v),
          margin: const EdgeInsets.only(bottom: 12),
        ),
        FilledButton.icon(
          onPressed: chosenSlides.isEmpty
              ? null
              : () => _downloadCarouselSlides(post, chosenSlides),
          icon: const Icon(Icons.download_rounded, size: 19),
          label: Text(
            chosenSlides.isEmpty
                ? 'Select Slides to Download'
                : 'Download Selected (${chosenSlides.length})',
          ),
        ),
      ],
    );
  }

  /// Complete YouTube Home Feed of saved items (multi-col grid on Desktop, 16:9 YouTube cards on Mobile).
  Widget _buildYouTubeHomeFeed(
    BuildContext context,
    List<DownloadItem> feedItems, {
    required int totalSavedCount,
    required double maxWidth,
  }) {
    final c = context.ytColors;
    final cols = maxWidth >= 1360
        ? 4
        : (maxWidth >= 1040 ? 3 : (maxWidth >= 700 ? 2 : 1));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.play_circle_filled_rounded, size: 19, color: c.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                totalSavedCount > 0
                    ? 'Your Library Feed'
                    : 'Ready to Stream & Save',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ),
            if (totalSavedCount > 0)
              TextButton(
                onPressed: () =>
                    ref.read(navigationTabProvider.notifier).selectTab(2),
                child: const Text('See all'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (feedItems.isEmpty)
          _buildStarterYouTubeCards(context, cols: cols)
        else if (_feedFilter == _HomeFeedFilter.music)
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: feedItems.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = feedItems[index];
              return _CompactAudioFeedTile(
                item: item,
                onOpen: () => _openSavedItem(item),
                onHide: () =>
                    confirmAndHideDownloadToPrivate(context, ref, item),
                onShare: () =>
                    ref.read(downloadsProvider.notifier).shareItem(item),
                onDelete: () => confirmAndDeleteDownload(context, ref, item),
              );
            },
          )
        else if (cols > 1)
          LayoutBuilder(
            builder: (context, gridConstraints) {
              const spacing = 16.0;
              final itemWidth =
                  (gridConstraints.maxWidth - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: 20,
                children: [
                  for (final item in feedItems)
                    SizedBox(
                      width: itemWidth,
                      child: _YouTubeFeedDownloadCard(
                        item: item,
                        onOpen: () => _openSavedItem(item),
                        onHide: () => confirmAndHideDownloadToPrivate(
                          context,
                          ref,
                          item,
                        ),
                        onShare: () =>
                            ref.read(downloadsProvider.notifier).shareItem(item),
                        onDelete: () =>
                            confirmAndDeleteDownload(context, ref, item),
                      ),
                    ),
                ],
              );
            },
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: feedItems.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final item = feedItems[index];
              return _NewPipeDownloadedRow(
                item: item,
                onOpen: () => _openSavedItem(item),
                onHide: () =>
                    confirmAndHideDownloadToPrivate(context, ref, item),
                onShare: () =>
                    ref.read(downloadsProvider.notifier).shareItem(item),
                onDelete: () => confirmAndDeleteDownload(context, ref, item),
              );
            },
          ),
      ],
    );
  }

  Widget _buildStarterYouTubeCards(BuildContext context, {required int cols}) {
    final c = context.ytColors;
    final cards = [
      (
        icon: Icons.ondemand_video_rounded,
        title: 'YouTube 4K, Shorts & Playlists',
        sub: 'Search above or paste any YouTube link for up to 4K HDR & Multi-Audio',
        badge: 'YouTube',
      ),
      (
        icon: Icons.video_library_rounded,
        title: 'Instagram Reels, Photos & Carousels',
        sub: 'Paste IG Reel or post links for instant slide & audio downloads',
        badge: 'Instagram',
      ),
      (
        icon: Icons.smart_display_rounded,
        title: 'Facebook Videos & Watch Reels',
        sub: 'Fast HD MP4 and 320kbps MP3 saving with pause/resume support',
        badge: 'Facebook',
      ),
    ];

    Widget buildStarterCard(({IconData icon, String title, String sub, String badge}) entry) {
      final isYt = entry.badge == 'YouTube';
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: isYt ? () => ref.read(analyzerProvider.notifier).fetchTrending() : null,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: c.softSurface.withValues(alpha: 0.5),
            border: Border.all(color: c.cardBorder),
          ),
          clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Container(
                color: c.heroBackground,
                padding: const EdgeInsets.all(16),
                child: Stack(
                  children: [
                    Center(
                      child: Icon(entry.icon, size: 46, color: c.accent),
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          entry.badge,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    entry.sub,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: c.muted,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      );
    }

    if (cols > 1) {
      final useCols = cols > 3 ? 3 : cols;
      return LayoutBuilder(
        builder: (context, gridConstraints) {
          const spacing = 16.0;
          final w = (gridConstraints.maxWidth - spacing * (useCols - 1)) / useCols;
          return Wrap(
            spacing: spacing,
            runSpacing: 16,
            children: [
              for (final card in cards) SizedBox(width: w, child: buildStarterCard(card)),
            ],
          );
        },
      );
    }

    return Column(
      children: [
        for (int i = 0; i < cards.length; i++) ...[
          buildStarterCard(cards[i]),
          if (i < cards.length - 1) const SizedBox(height: 14),
        ],
      ],
    );
  }

  Widget _buildLoadingSkeleton(BuildContext context, {required bool wide}) {
    final c = context.ytColors;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: wide ? 160 : 112,
              height: wide ? 90 : 64,
              decoration: BoxDecoration(
                color: c.softSurface,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 14,
                    decoration: BoxDecoration(
                      color: c.softSurface,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    height: 12,
                    width: 160,
                    decoration: BoxDecoration(
                      color: c.softSurface,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Fetching available streams...',
                    style: TextStyle(fontSize: 12, color: c.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _YouTubeFeedDownloadCard extends StatelessWidget {
  final DownloadItem item;
  final VoidCallback onOpen;
  final VoidCallback onHide;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  const _YouTubeFeedDownloadCard({
    required this.item,
    required this.onOpen,
    required this.onHide,
    required this.onShare,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final avatarChar = item.uploader.trim().isNotEmpty
        ? item.uploader.trim()[0].toUpperCase()
        : 'Y';
    final kindIcon = item.isImage
        ? Icons.image_rounded
        : (item.mediaKind == 'audio'
            ? Icons.headphones_rounded
            : Icons.play_arrow_rounded);

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: c.softSurface,
                    child: CachedMediaThumb(
                      item: item,
                      fallbackBuilder: (_) => _FeedFallbackArtwork(
                        mediaKind: item.mediaKind,
                        isImage: item.isImage,
                        icon: kindIcon,
                      ),
                    ),
                  ),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.84),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${item.qualityLabel} • ${item.format}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 10, 0, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: c.softSurface,
                  child: item.mediaKind == 'audio'
                      ? Icon(Icons.music_note_rounded, size: 17, color: c.accent)
                      : Text(
                          avatarChar,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: c.ink,
                          ),
                        ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                          height: 1.28,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.totalBytes > 0
                            ? '${item.uploader} • ${Formatters.bytes(item.totalBytes)}'
                            : item.uploader,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.muted),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.more_vert_rounded, size: 19, color: c.muted),
                  onSelected: (val) {
                    if (val == 'open') onOpen();
                    if (val == 'hide') onHide();
                    if (val == 'share') onShare();
                    if (val == 'delete') onDelete();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'open', child: Text('Play / Open')),
                    PopupMenuItem(
                      value: 'hide',
                      child: Text('Move to Private Folder'),
                    ),
                    PopupMenuItem(value: 'share', child: Text('Share / Reveal')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NewPipeDownloadedRow extends StatelessWidget {
  final DownloadItem item;
  final VoidCallback onOpen;
  final VoidCallback onHide;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  const _NewPipeDownloadedRow({
    required this.item,
    required this.onOpen,
    required this.onHide,
    required this.onShare,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final kindIcon = item.isImage
        ? Icons.image_rounded
        : (item.mediaKind == 'audio'
            ? Icons.headphones_rounded
            : Icons.play_arrow_rounded);

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 136,
                height: 76,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      color: c.softSurface,
                      child: CachedMediaThumb(
                        item: item,
                        fallbackBuilder: (_) => _FeedFallbackArtwork(
                          mediaKind: item.mediaKind,
                          isImage: item.isImage,
                          icon: kindIcon,
                        ),
                      ),
                    ),
                    Positioned(
                      right: 5,
                      bottom: 5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.84),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '${item.qualityLabel} • ${item.format}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.totalBytes > 0
                        ? '${item.uploader} • ${Formatters.bytes(item.totalBytes)}'
                        : item.uploader,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: c.muted),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              padding: EdgeInsets.zero,
              icon: Icon(Icons.more_vert_rounded, size: 19, color: c.muted),
              onSelected: (val) {
                if (val == 'open') onOpen();
                if (val == 'hide') onHide();
                if (val == 'share') onShare();
                if (val == 'delete') onDelete();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'open', child: Text('Play / Open')),
                PopupMenuItem(
                  value: 'hide',
                  child: Text('Move to Private Folder'),
                ),
                PopupMenuItem(value: 'share', child: Text('Share / Reveal')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactAudioFeedTile extends StatelessWidget {
  final DownloadItem item;
  final VoidCallback onOpen;
  final VoidCallback onHide;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  const _CompactAudioFeedTile({
    required this.item,
    required this.onOpen,
    required this.onHide,
    required this.onShare,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 54,
                  height: 54,
                  child: CachedMediaThumb(
                    item: item,
                    fallbackBuilder: (_) => Container(
                      color: c.accent.withValues(alpha: 0.14),
                      child: Icon(Icons.music_note_rounded, color: c.accent),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${item.uploader} • ${item.qualityLabel} • ${item.format}'
                      '${item.totalBytes > 0 ? ' • ${Formatters.bytes(item.totalBytes)}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: c.muted),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Play',
                onPressed: onOpen,
                icon: Icon(
                  Icons.play_circle_filled_rounded,
                  color: c.accent,
                  size: 30,
                ),
              ),
              PopupMenuButton<String>(
                padding: EdgeInsets.zero,
                icon: Icon(Icons.more_vert_rounded, size: 19, color: c.muted),
                onSelected: (val) {
                  if (val == 'open') onOpen();
                  if (val == 'hide') onHide();
                  if (val == 'share') onShare();
                  if (val == 'delete') onDelete();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'open', child: Text('Play / Open')),
                  PopupMenuItem(
                    value: 'hide',
                    child: Text('Move to Private Folder'),
                  ),
                  PopupMenuItem(value: 'share', child: Text('Share / Reveal')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeedFallbackArtwork extends StatelessWidget {
  final String mediaKind;
  final bool isImage;
  final IconData icon;

  const _FeedFallbackArtwork({
    required this.mediaKind,
    required this.isImage,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final isAudio = mediaKind == 'audio' && !isImage;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isAudio
              ? [
                  c.heroBackground,
                  c.accent.withValues(alpha: 0.28),
                ]
              : [c.softSurface, c.heroBackground.withValues(alpha: 0.14)],
        ),
      ),
      child: Center(
        child: Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: isAudio ? c.accent : Colors.black.withValues(alpha: 0.35),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 28,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _StreamSummaryBox extends StatelessWidget {
  final String title;
  final String subtitle;
  final String sizeText;

  const _StreamSummaryBox({
    required this.title,
    required this.subtitle,
    required this.sizeText,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.softSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.cardBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11.5, color: c.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            sizeText,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
        ],
      ),
    );
  }
}
