import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/download_item.dart';
import '../../models/media_analysis.dart';
import '../../providers/analyzer_provider.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/delete_download_dialog.dart';
import '../../widgets/download_item_tile.dart';
import '../../widgets/duplicate_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/url_analyzer_card.dart';
import '../../widgets/yt_flow_logo.dart';

/// Tab 1: Home dashboard with YT Flow branding, analyzer, quick selectors, recent downloads & quick settings.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String _selectedKind = 'video';
  int? _selectedVideoIndex;
  int? _selectedAudioIndex;

  VideoStreamOption? _resolveSelectedVideo(AnalyzedVideo video) {
    if (video.videoOptions.isEmpty) return null;
    if (_selectedVideoIndex != null &&
        _selectedVideoIndex! >= 0 &&
        _selectedVideoIndex! < video.videoOptions.length) {
      return video.videoOptions[_selectedVideoIndex!];
    }
    final defaultRes = ref.read(settingsProvider).defaultVideoResolution;
    final preferred = video.videoOptions.where((v) => v.resolution == defaultRes);
    if (preferred.isNotEmpty) return preferred.first;
    return video.videoOptions.first;
  }

  AudioStreamOption? _resolveSelectedAudio(AnalyzedVideo video) {
    if (video.audioOptions.isEmpty) return null;
    if (_selectedAudioIndex != null &&
        _selectedAudioIndex! >= 0 &&
        _selectedAudioIndex! < video.audioOptions.length) {
      return video.audioOptions[_selectedAudioIndex!];
    }
    final s = ref.read(settingsProvider);
    final match = video.audioOptions.where(
      (a) =>
          a.format == s.defaultAudioFormat &&
          a.bitrateKbps == s.defaultAudioBitrateKbps,
    );
    if (match.isNotEmpty) return match.first;
    final fmtMatch = video.audioOptions.where((a) => a.format == s.defaultAudioFormat);
    if (fmtMatch.isNotEmpty) return fmtMatch.first;
    return video.audioOptions.first;
  }

  Future<void> _startQuickDownload(AnalyzedVideo video) async {
    if (_selectedKind == 'video') {
      final opt = _resolveSelectedVideo(video);
      if (opt == null) return;
      final proceed = await confirmDuplicateIfAny(
        context,
        ref,
        pageUrl: video.url,
        mediaKind: 'video',
        qualityLabel: opt.qualityLabel,
        format: opt.format,
      );
      if (!proceed || !mounted) return;
      await ref.read(downloadsProvider.notifier).enqueueVideo(video, opt);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Downloading ${opt.qualityLabel} ${opt.format}...'),
        ),
      );
    } else {
      final opt = _resolveSelectedAudio(video);
      if (opt == null) return;
      final proceed = await confirmDuplicateIfAny(
        context,
        ref,
        pageUrl: video.url,
        mediaKind: 'audio',
        qualityLabel: opt.qualityLabel,
        format: opt.format,
      );
      if (!proceed || !mounted) return;
      await ref.read(downloadsProvider.notifier).enqueueAudio(video, opt);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Downloading ${opt.format} (${opt.qualityLabel})...'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final analyzer = ref.watch(analyzerProvider);
    final settings = ref.watch(settingsProvider);
    final downloads = ref.watch(downloadsProvider);
    final recentCompleted = downloads
        .where((d) => d.status == DownloadStatus.completed)
        .take(3)
        .toList();

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              _buildHeader(context, settings.themeMode),
              const SizedBox(height: 16),
              UrlAnalyzerCard(
                initialText: analyzer.inputText,
                isLoading: analyzer.isLoading,
                errorText: analyzer.errorMessage,
                clipboardCandidate: analyzer.clipboardCandidate,
                onDismissClipboard: () => ref
                    .read(analyzerProvider.notifier)
                    .dismissClipboardCandidate(),
                onAnalyze: (input) {
                  setState(() {
                    _selectedVideoIndex = null;
                    _selectedAudioIndex = null;
                  });
                  ref.read(analyzerProvider.notifier).analyze(input);
                },
              ),
              if (analyzer.isLoading) ...[
                const SizedBox(height: 16),
                const _AnalysisSkeletonCard(),
              ] else if (analyzer.searchResults.isNotEmpty) ...[
                const SizedBox(height: 18),
                _buildSearchResults(context, analyzer),
              ] else if (analyzer.activeVideo != null) ...[
                const SizedBox(height: 18),
                _buildAnalyzedQuickCard(context, analyzer.activeVideo!),
              ],
              const SizedBox(height: 20),
              _buildQuickSettingsCard(context),
              const SizedBox(height: 20),
              _buildRecentDownloadsSection(context, recentCompleted),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(BuildContext context, ThemeMode mode) {
    final c = context.ytColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: c.softSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.cardBorder),
          ),
          child: const YtFlowLogo(size: 32, compactMark: true),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppConstants.appName,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                  letterSpacing: -0.4,
                ),
              ),
              Text(
                AppConstants.appTagline,
                style: TextStyle(fontSize: 12, color: c.muted),
              ),
            ],
          ),
        ),
        IconButton.outlined(
          tooltip: 'Toggle theme',
          onPressed: () {
            final next = isDark ? ThemeMode.light : ThemeMode.dark;
            ref.read(settingsProvider.notifier).setThemeMode(next);
          },
          icon: Icon(
            isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
            size: 20,
          ),
        ),
      ],
    );
  }

  Widget _buildSearchResults(BuildContext context, AnalyzerState analyzer) {
    final c = context.ytColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Search Results for "${analyzer.searchQuery ?? ''}"',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: c.ink,
          ),
        ),
        const SizedBox(height: 10),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: analyzer.searchResults.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, idx) {
            final entry = analyzer.searchResults[idx];
            return Card(
              child: ListTile(
                contentPadding: const EdgeInsets.all(10),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 84,
                    height: 54,
                    color: c.softSurface,
                    child: entry.thumbnailUrl.isNotEmpty
                        ? Image.network(
                            entry.thumbnailUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                Icon(Icons.play_circle_outline, color: c.muted),
                          )
                        : Icon(Icons.play_circle_outline, color: c.muted),
                  ),
                ),
                title: Text(
                  entry.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                subtitle: Text(
                  entry.itemType == 'playlist'
                      ? '${entry.uploader} • Playlist (${entry.streamCount} videos)'
                      : '${entry.uploader} • ${Formatters.duration(entry.durationSeconds)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: c.muted),
                ),
                trailing: Icon(Icons.arrow_forward_ios_rounded, size: 15, color: c.muted),
                onTap: () {
                  setState(() {
                    _selectedVideoIndex = null;
                    _selectedAudioIndex = null;
                  });
                  ref.read(analyzerProvider.notifier).analyze(entry.url);
                },
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildAnalyzedQuickCard(BuildContext context, AnalyzedVideo video) {
    final c = context.ytColors;
    final selectedVideo = _resolveSelectedVideo(video);
    final selectedAudio = _resolveSelectedAudio(video);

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
                    child: video.thumbnailUrl.isNotEmpty
                        ? Image.network(
                            video.thumbnailUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                Icon(Icons.movie_rounded, color: c.muted),
                          )
                        : Icon(Icons.movie_rounded, color: c.muted),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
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
                      const SizedBox(height: 4),
                      Text(
                        '${Formatters.duration(video.durationSeconds)}${video.viewCount > 0 ? ' • ${Formatters.views(video.viewCount)}' : ''}',
                        style: TextStyle(fontSize: 11.5, color: c.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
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
            const SizedBox(height: 12),
            if (_selectedKind == 'video') ...[
              if (video.videoOptions.isEmpty)
                Text(
                  'No video streams found for this link.',
                  style: TextStyle(fontSize: 13, color: c.muted),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(video.videoOptions.length, (i) {
                    final opt = video.videoOptions[i];
                    final active = selectedVideo == opt;
                    return ChoiceChip(
                      label: Text('${opt.qualityLabel} • ${opt.format}'),
                      selected: active,
                      onSelected: (_) => setState(() => _selectedVideoIndex = i),
                    );
                  }),
                ),
              if (selectedVideo != null) ...[
                const SizedBox(height: 10),
                Text(
                  'Selected: ${selectedVideo.qualityLabel} ${selectedVideo.format} (${selectedVideo.codec}) • ${Formatters.bytes(selectedVideo.estimatedBytes, estimated: selectedVideo.isEstimatedSize)}',
                  style: TextStyle(fontSize: 12.5, color: c.muted),
                ),
              ],
            ] else ...[
              if (video.audioOptions.isEmpty)
                Text(
                  'No audio streams found for this link.',
                  style: TextStyle(fontSize: 13, color: c.muted),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(video.audioOptions.length, (i) {
                    final opt = video.audioOptions[i];
                    final active = selectedAudio == opt;
                    return ChoiceChip(
                      label: Text('${opt.format} ${opt.qualityLabel}'),
                      selected: active,
                      onSelected: (_) => setState(() => _selectedAudioIndex = i),
                    );
                  }),
                ),
              if (selectedAudio != null) ...[
                const SizedBox(height: 10),
                Text(
                  'Selected: ${selectedAudio.format} • ${selectedAudio.qualityLabel} • ${Formatters.bytes(selectedAudio.estimatedBytes, estimated: selectedAudio.isEstimatedSize)}',
                  style: TextStyle(fontSize: 12.5, color: c.muted),
                ),
              ],
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      ref
                          .read(navigationTabProvider.notifier)
                          .selectTab(_selectedKind == 'video' ? 1 : 2);
                    },
                    child: Text(
                      _selectedKind == 'video' ? 'All Video Options' : 'All Audio Options',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (_selectedKind == 'video'
                            ? selectedVideo == null
                            : selectedAudio == null)
                        ? null
                        : () => _startQuickDownload(video),
                    icon: const Icon(Icons.download_rounded, size: 19),
                    label: const Text('Download'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickSettingsCard(BuildContext context) {
    final c = context.ytColors;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Quick Download Settings',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      ref.read(navigationTabProvider.notifier).selectTab(4),
                  child: const Text('All Settings'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.high_quality_rounded, size: 17),
                  label: Text(
                    'Video: ${Formatters.resolutionLabel(settings.defaultVideoResolution)} ${settings.defaultVideoFormat}',
                  ),
                  onPressed: () {
                    const presets = [360, 480, 720, 1080];
                    final nextIdx =
                        (presets.indexOf(settings.defaultVideoResolution) + 1) %
                            presets.length;
                    notifier.setDefaultVideoResolution(presets[nextIdx]);
                  },
                ),
                ActionChip(
                  avatar: const Icon(Icons.audiotrack_rounded, size: 17),
                  label: Text(
                    'Audio: ${settings.defaultAudioFormat}${settings.defaultAudioFormat == 'MP3' ? ' ${settings.defaultAudioBitrateKbps}k' : ''}',
                  ),
                  onPressed: () {
                    const formats = ['MP3', 'M4A', 'OPUS'];
                    final nextIdx =
                        (formats.indexOf(settings.defaultAudioFormat) + 1) %
                            formats.length;
                    notifier.setDefaultAudioFormat(formats[nextIdx]);
                  },
                ),
                FilterChip(
                  avatar: const Icon(Icons.wifi_rounded, size: 17),
                  label: const Text('Wi-Fi Only'),
                  selected: settings.wifiOnly,
                  onSelected: (v) => notifier.setWifiOnly(v),
                ),
              ],
            ),
          ],
        ),
      ),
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
                    ref.read(navigationTabProvider.notifier).selectTab(3),
                child: const Text('View All'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (recent.isEmpty)
          const EmptyStateCard(
            icon: Icons.download_done_rounded,
            title: 'No Downloads Yet',
            subtitle:
                'Paste a YouTube link above or share a video directly from the YouTube app to get started.',
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: recent.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = recent[index];
              return DownloadItemTile(
                item: item,
                onOpen: () =>
                    ref.read(downloadsProvider.notifier).openItem(item),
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
