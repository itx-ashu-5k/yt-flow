import 'package:material_ui/material_ui.dart';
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

/// Tab 2: Dedicated Video Downloader with 144p–4K resolution & MP4/WebM format selection.
class VideoScreen extends ConsumerStatefulWidget {
  const VideoScreen({super.key});

  @override
  ConsumerState<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends ConsumerState<VideoScreen> {
  String? _lastVideoUrl;
  int _selectedResolution = 720;
  String _selectedFormat = 'MP4';

  void _syncDefaultsForVideo(AnalyzedVideo video) {
    if (_lastVideoUrl == video.url) return;
    _lastVideoUrl = video.url;
    if (video.videoOptions.isEmpty) return;

    final settings = ref.read(settingsProvider);
    final preferredRes = settings.defaultVideoResolution;
    final availableRes = video.videoOptions.map((e) => e.resolution).toSet();

    if (availableRes.contains(preferredRes)) {
      _selectedResolution = preferredRes;
    } else {
      // Pick closest resolution <= preferred, or highest available
      final sorted = availableRes.toList()..sort();
      final lowerOrEq = sorted.where((r) => r <= preferredRes).toList();
      _selectedResolution =
          lowerOrEq.isNotEmpty ? lowerOrEq.last : sorted.last;
    }

    _selectedFormat = _pickBestFormatForResolution(
      video,
      _selectedResolution,
      preferFormat: settings.defaultVideoFormat,
    );
  }

  String _pickBestFormatForResolution(
    AnalyzedVideo video,
    int resolution, {
    String? preferFormat,
  }) {
    final opts = video.videoOptions.where((v) => v.resolution == resolution).toList();
    if (opts.isEmpty) return 'MP4';
    // Option A: Prefer MP4 for 144p-1080p wherever available; WebM fallback for 1440p/4K
    if (resolution <= 1080) {
      if (preferFormat != null &&
          opts.any((v) => v.format.toUpperCase() == preferFormat.toUpperCase())) {
        return opts
            .firstWhere((v) => v.format.toUpperCase() == preferFormat.toUpperCase())
            .format;
      }
      if (opts.any((v) => v.format == 'MP4')) return 'MP4';
    } else {
      if (opts.any((v) => v.format == 'MP4')) return 'MP4';
      if (opts.any((v) => v.format == 'WebM')) return 'WebM';
    }
    return opts.first.format;
  }

  VideoStreamOption? _currentOption(AnalyzedVideo video) {
    final exact = video.videoOptions.where(
      (v) => v.resolution == _selectedResolution && v.format == _selectedFormat,
    );
    if (exact.isNotEmpty) return exact.first;
    final anyAtRes = video.videoOptions.where(
      (v) => v.resolution == _selectedResolution,
    );
    if (anyAtRes.isNotEmpty) return anyAtRes.first;
    return video.videoOptions.isNotEmpty ? video.videoOptions.first : null;
  }

  Future<void> _downloadVideo(
    AnalyzedVideo video,
    VideoStreamOption option,
  ) async {
    final proceed = await confirmDuplicateIfAny(
      context,
      ref,
      pageUrl: video.url,
      mediaKind: 'video',
      qualityLabel: option.qualityLabel,
      format: option.format,
    );
    if (!proceed || !mounted) return;

    await ref.read(downloadsProvider.notifier).enqueueVideo(video, option);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Queued ${option.qualityLabel} ${option.format} download'),
        action: SnackBarAction(
          label: 'View',
          onPressed: () =>
              ref.read(navigationTabProvider.notifier).selectTab(3),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final analyzer = ref.watch(analyzerProvider);
    final video = analyzer.activeVideo;
    final videoHistory = ref
        .watch(downloadsProvider)
        .where((d) => d.isVideo && d.status == DownloadStatus.completed)
        .toList();

    if (video != null) {
      _syncDefaultsForVideo(video);
    }

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Text(
                'Video Downloader',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '144p–1080p MP4 • 1440p & 4K MP4/WebM support',
                style: TextStyle(fontSize: 13, color: c.muted),
              ),
              const SizedBox(height: 14),
              UrlAnalyzerCard(
                initialText: analyzer.inputText,
                isLoading: analyzer.isLoading,
                errorText: analyzer.errorMessage,
                onAnalyze: (input) =>
                    ref.read(analyzerProvider.notifier).analyze(input),
              ),
              const SizedBox(height: 16),
              if (video == null)
                const EmptyStateCard(
                  icon: Icons.ondemand_video_rounded,
                  title: 'No Video Analyzed',
                  subtitle:
                      'Paste a video URL above or pick a video from Home search to see all 144p–4K download options.',
                )
              else
                _buildVideoConfigurator(context, video),
              const SizedBox(height: 24),
              Text(
                'Video Download History',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 10),
              if (videoHistory.isEmpty)
                const EmptyStateCard(
                  icon: Icons.video_library_outlined,
                  title: 'No Downloaded Videos Yet',
                  subtitle: 'Completed video downloads will appear here.',
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: videoHistory.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final item = videoHistory[idx];
                    return DownloadItemTile(
                      item: item,
                      onOpen: () =>
                          ref.read(downloadsProvider.notifier).openItem(item),
                      onShare: () =>
                          ref.read(downloadsProvider.notifier).shareItem(item),
                      onDelete: () =>
                          confirmAndDeleteDownload(context, ref, item),
                    );
                  },
                ),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildVideoConfigurator(BuildContext context, AnalyzedVideo video) {
    final c = context.ytColors;
    final availableResolutions =
        video.videoOptions.map((v) => v.resolution).toSet();
    final formatsAtRes = video.videoOptions
        .where((v) => v.resolution == _selectedResolution)
        .map((v) => v.format)
        .toSet();
    final selectedOpt = _currentOption(video);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (video.thumbnailUrl.isNotEmpty)
                      Image.network(
                        video.thumbnailUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          color: c.softSurface,
                          child: Icon(Icons.movie_rounded, size: 42, color: c.muted),
                        ),
                      )
                    else
                      Container(
                        color: c.softSurface,
                        child: Icon(Icons.movie_rounded, size: 42, color: c.muted),
                      ),
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          Formatters.duration(video.durationSeconds),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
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
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${video.uploader}${video.viewCount > 0 ? ' • ${Formatters.views(video.viewCount)}' : ''}',
              style: TextStyle(fontSize: 13, color: c.muted),
            ),
            const SizedBox(height: 16),
            Text(
              'Video Quality',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: AppConstants.standardVideoResolutions.map((res) {
                final available = availableResolutions.contains(res);
                final selected = available && _selectedResolution == res;
                return ChoiceChip(
                  label: Text(Formatters.resolutionLabel(res)),
                  selected: selected,
                  onSelected: available
                      ? (_) {
                          setState(() {
                            _selectedResolution = res;
                            _selectedFormat =
                                _pickBestFormatForResolution(video, res);
                          });
                        }
                      : null,
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            Text(
              'Format',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              children: ['MP4', 'WebM'].map((fmt) {
                final available = formatsAtRes.contains(fmt);
                final selected = available && _selectedFormat == fmt;
                return ChoiceChip(
                  label: Text(
                    fmt == 'WebM' && _selectedResolution >= 1440 && !formatsAtRes.contains('MP4')
                        ? 'WebM (VP9 High-Res)'
                        : fmt,
                  ),
                  selected: selected,
                  onSelected: available
                      ? (_) => setState(() => _selectedFormat = fmt)
                      : null,
                );
              }).toList(),
            ),
            if (selectedOpt != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.softSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.cardBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${selectedOpt.qualityLabel} • ${selectedOpt.format}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Codec: ${selectedOpt.codec.toUpperCase()} • ${selectedOpt.fps} fps${selectedOpt.needsMuxing ? ' • Auto-Muxed' : ''}',
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                      ],
                    ),
                    Text(
                      Formatters.bytes(
                        selectedOpt.estimatedBytes,
                        estimated: selectedOpt.isEstimatedSize,
                      ),
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => _downloadVideo(video, selectedOpt),
                icon: const Icon(Icons.download_rounded),
                label: Text(
                  'Download ${selectedOpt.qualityLabel} (${selectedOpt.format})',
                ),
              ),
            ] else ...[
              const SizedBox(height: 12),
              Text(
                'No downloadable video streams were exposed for this item.',
                style: TextStyle(fontSize: 13, color: c.danger),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
