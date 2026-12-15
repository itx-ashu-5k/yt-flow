import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/download_item.dart';
import '../../models/media_analysis.dart';
import '../../providers/analyzer_provider.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/media_player_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/private_vault_provider.dart';
import '../../providers/pro_provider.dart';
import '../../providers/search_history_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/delete_download_dialog.dart';
import '../../widgets/download_item_tile.dart';
import '../../widgets/download_started_popup.dart';
import '../../widgets/duplicate_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/image_preview_dialog.dart';
import '../../widgets/private_download_toggle.dart';
import '../../widgets/url_analyzer_card.dart';
import '../../widgets/vault_pin_dialogs.dart';
import '../../widgets/yt_flow_logo.dart';
import '../settings/pro_upgrade_screen.dart';

/// Tab 1: Home dashboard with YT Flow branding, URL/search analyzer, full Video/Audio/Photo selectors & recent downloads.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String _selectedKind = 'video';
  String? _lastVideoUrl;
  int _selectedResolution = 720;
  String _selectedVideoFormat = 'MP4';
  String _selectedAudioFormat = 'MP3';
  int _selectedAudioBitrateKbps = 192;
  String _selectedAudioTrackKey = '';
  final Set<int> _selectedSlideIndices = {};
  bool _saveToPrivateFolder = false;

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
    final opts = video.videoOptions.where((v) => v.resolution == resolution).toList();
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
      (v) => v.resolution == _selectedResolution && v.format == _selectedVideoFormat,
    );
    if (exact.isNotEmpty) return exact.first;
    final atRes = video.videoOptions.where((v) => v.resolution == _selectedResolution);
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
    final byFmt = video.audioOptions.where((a) => a.format == _selectedAudioFormat);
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

  @override
  Widget build(BuildContext context) {
    final analyzer = ref.watch(analyzerProvider);
    final isWindowsDesktop =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final searchHistory =
        isWindowsDesktop ? ref.watch(searchHistoryProvider) : const <String>[];
    final downloads = ref.watch(downloadsProvider);
    final recentCompleted = downloads
        .where((d) => !d.isPrivate && d.status == DownloadStatus.completed)
        .take(3)
        .toList();

    if (analyzer.activeVideo != null) {
      _syncDefaults(analyzer.activeVideo!);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final horizontalPad = wide ? 28.0 : 16.0;

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                horizontalPad,
                wide ? 16 : 10,
                horizontalPad,
                28,
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: wide ? 960 : double.infinity,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildHeader(context),
                          const SizedBox(height: 12),
                          UrlAnalyzerCard(
                            initialText: analyzer.inputText,
                            isLoading: analyzer.isLoading,
                            errorText: analyzer.errorMessage,
                            clipboardCandidate: analyzer.clipboardCandidate,
                            searchHistory: searchHistory,
                            onRemoveHistoryItem: isWindowsDesktop
                                ? (q) => ref
                                    .read(searchHistoryProvider.notifier)
                                    .removeEntry(q)
                                : null,
                            onClearHistory: isWindowsDesktop
                                ? () => ref
                                    .read(searchHistoryProvider.notifier)
                                    .clearAll()
                                : null,
                            onDismissClipboard: () => ref
                                .read(analyzerProvider.notifier)
                                .dismissClipboardCandidate(),
                            onAnalyze: (input) {
                              _lastVideoUrl = null;
                              ref.read(analyzerProvider.notifier).analyze(input);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (analyzer.isLoading) ...[
                    const SizedBox(height: 16),
                    Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: wide ? 960 : double.infinity,
                        ),
                        child: const _AnalysisSkeletonCard(),
                      ),
                    ),
                  ] else if (analyzer.searchResults.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    _buildSearchResults(
                      context,
                      analyzer,
                      maxWidth: constraints.maxWidth,
                    ),
                  ] else if (analyzer.activeVideo != null) ...[
                    const SizedBox(height: 18),
                    Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: wide ? 960 : double.infinity,
                        ),
                        child: _buildAnalyzedCard(context, analyzer.activeVideo!),
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  _buildRecentDownloadsSection(context, recentCompleted),
                ]),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final c = context.ytColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Row(
      children: [
        const YtFlowLogo(size: 32),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppConstants.appName,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: c.ink,
                  letterSpacing: -0.5,
                ),
              ),
              Text(
                AppConstants.appTagline,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: c.muted),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Toggle theme',
          onPressed: () {
            final next = isDark ? ThemeMode.light : ThemeMode.dark;
            ref.read(settingsProvider.notifier).setThemeMode(next);
          },
          icon: Icon(
            isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
            size: 22,
          ),
        ),
      ],
    );
  }

  Widget _buildSearchResults(
    BuildContext context,
    AnalyzerState analyzer, {
    double maxWidth = 600,
  }) {
    final c = context.ytColors;
    final cols = maxWidth >= 1180 ? 3 : (maxWidth >= 760 ? 2 : 1);

    Widget buildResultCard(MediaListEntry entry) {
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
      final avatarChar = entry.uploader.trim().isNotEmpty
          ? entry.uploader.trim()[0].toUpperCase()
          : 'Y';

      return Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            _lastVideoUrl = null;
            ref.read(analyzerProvider.notifier).analyze(entry.url);
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      color: c.softSurface,
                      child: entry.thumbnailUrl.isNotEmpty
                          ? Image.network(
                              entry.thumbnailUrl,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Icon(
                                entry.itemType == 'channel'
                                    ? Icons.account_circle_outlined
                                    : Icons.play_circle_outline,
                                size: 42,
                                color: c.muted,
                              ),
                            )
                          : Icon(
                              entry.itemType == 'channel'
                                  ? Icons.account_circle_outlined
                                  : Icons.play_circle_outline,
                              size: 42,
                              color: c.muted,
                            ),
                    ),
                    if (badgeText.isNotEmpty)
                      Positioned(
                        right: 10,
                        bottom: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.82),
                            borderRadius: BorderRadius.circular(6),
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
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 18,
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
                            entry.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                              height: 1.3,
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
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Analyze & Download',
                      onPressed: () {
                        _lastVideoUrl = null;
                        ref.read(analyzerProvider.notifier).analyze(entry.url);
                      },
                      style: IconButton.styleFrom(
                        backgroundColor: c.softSurface,
                        foregroundColor: c.ink,
                      ),
                      icon: const Icon(Icons.download_rounded, size: 19),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 4,
              height: 16,
              decoration: BoxDecoration(
                color: c.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Results for "${analyzer.searchQuery ?? ''}"',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (cols > 1)
          LayoutBuilder(
            builder: (context, gridConstraints) {
              const spacing = 16.0;
              final itemWidth =
                  (gridConstraints.maxWidth - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final entry in analyzer.searchResults)
                    SizedBox(width: itemWidth, child: buildResultCard(entry)),
                ],
              );
            },
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: analyzer.searchResults.length,
            separatorBuilder: (_, _) => const SizedBox(height: 16),
            itemBuilder: (context, idx) =>
                buildResultCard(analyzer.searchResults[idx]),
          ),
      ],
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

  Widget _buildAnalyzedCard(BuildContext context, AnalyzedVideo video) {
    final c = context.ytColors;
    final isPro = ref.watch(proProvider).isPro;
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
    final audioOptionsForFmt =
        video.audioOptions.where((a) => a.format == _selectedAudioFormat).toList();
    final selectedAudioOpt = _currentAudioOption(video);
    final selectedTrack =
        video.audioTracks.length > 1 ? _currentAudioTrack(video) : null;
    final trackSuffix = (selectedTrack != null && !selectedTrack.isOriginal)
        ? ' • ${selectedTrack.label}'
        : '';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 112,
                    height: 68,
                    color: c.softSurface,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (video.thumbnailUrl.isNotEmpty)
                          Image.network(
                            video.thumbnailUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Icon(
                              isPhotoOrCarousel
                                  ? Icons.photo_library_rounded
                                  : Icons.movie_rounded,
                              color: c.muted,
                            ),
                          )
                        else
                          Icon(
                            isPhotoOrCarousel
                                ? Icons.photo_library_rounded
                                : Icons.movie_rounded,
                            color: c.muted,
                          ),
                        if (video.durationSeconds > 0)
                          Positioned(
                            right: 5,
                            bottom: 5,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.78),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                Formatters.duration(video.durationSeconds),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (video.isSocialMedia || video.isPhotoOnly || video.isCarousel) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: c.softSurface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: c.cardBorder),
                          ),
                          child: Text(
                            Formatters.platformLabel(
                              video.platform,
                              video.mediaSubType,
                            ),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                        ),
                      ],
                      Text(
                        video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        video.uploader,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: c.muted),
                      ),
                      if (video.viewCount > 0) ...[
                        const SizedBox(height: 3),
                        Text(
                          Formatters.views(video.viewCount),
                          style: TextStyle(fontSize: 11.5, color: c.muted),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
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
                        ? selectedTrack.bytesForVideoContainer(selectedVideoOpt.format)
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
                  children: (video.isSocialMedia && !availableAudioFormats.contains('M4A') && !availableAudioFormats.contains('OPUS')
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
          borderRadius: BorderRadius.circular(14),
          child: Container(
            constraints: const BoxConstraints(maxHeight: 240),
            color: c.softSurface,
            child: Image.network(
              photo.url,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                height: 120,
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
              final thumb = slide.thumbnailUrl.isNotEmpty
                  ? slide.thumbnailUrl
                  : slide.url;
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
                        child: thumb.isNotEmpty
                            ? Image.network(
                                thumb,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Icon(
                                  slide.isVideo
                                      ? Icons.videocam_rounded
                                      : Icons.image_rounded,
                                  color: c.muted,
                                ),
                              )
                            : Icon(
                                slide.isVideo
                                    ? Icons.videocam_rounded
                                    : Icons.image_rounded,
                                color: c.muted,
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

  Widget _buildRecentDownloadsSection(
    BuildContext context,
    List<DownloadItem> recent,
  ) {
    final c = context.ytColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Recent Downloads',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            if (recent.isNotEmpty)
              TextButton(
                onPressed: () =>
                    ref.read(navigationTabProvider.notifier).selectTab(2),
                child: const Text('Files'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (recent.isEmpty)
          const EmptyStateCard(
            icon: Icons.download_done_rounded,
            title: 'No Downloads Yet',
            subtitle:
                'Paste a YouTube, Instagram, or Facebook link above — or tap Share -> YT Flow inside those apps.',
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: recent.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = recent[index];
              return DownloadItemTile(
                item: item,
                onOpen: () async {
                  if (item.isImage) {
                    await showDownloadedImagePreview(context, ref, item);
                    return;
                  }
                  final completedAll = ref
                      .read(downloadsProvider)
                      .where((d) =>
                          !d.isPrivate && d.status == DownloadStatus.completed)
                      .toList();
                  final ok = await ref
                      .read(mediaPlayerProvider.notifier)
                      .openItem(item, completedAll);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Could not play file. It may have been moved or deleted.',
                        ),
                      ),
                    );
                  }
                },
                onHideToPrivate: () =>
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

class _AnalysisSkeletonCard extends StatelessWidget {
  const _AnalysisSkeletonCard();

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 104,
              height: 64,
              decoration: BoxDecoration(
                color: c.softSurface,
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            const SizedBox(width: 12),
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
                    width: 140,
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
