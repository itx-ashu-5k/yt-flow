import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

/// Tab 3: Audio-Only Downloader supporting MP3, M4A, and OPUS with bitrate & size estimates.
class AudioScreen extends ConsumerStatefulWidget {
  const AudioScreen({super.key});

  @override
  ConsumerState<AudioScreen> createState() => _AudioScreenState();
}

class _AudioScreenState extends ConsumerState<AudioScreen> {
  String? _lastUrl;
  String _selectedFormat = 'MP3';
  int _selectedBitrateKbps = 192;

  void _syncDefaults(AnalyzedVideo video) {
    if (_lastUrl == video.url) return;
    _lastUrl = video.url;
    if (video.audioOptions.isEmpty) return;

    final s = ref.read(settingsProvider);
    final formats = video.audioOptions.map((a) => a.format).toSet();
    _selectedFormat = formats.contains(s.defaultAudioFormat)
        ? s.defaultAudioFormat
        : video.audioOptions.first.format;

    _selectedBitrateKbps = _pickBestBitrateForFormat(
      video,
      _selectedFormat,
      preferredKbps: s.defaultAudioBitrateKbps,
    );
  }

  int _pickBestBitrateForFormat(
    AnalyzedVideo video,
    String format, {
    int? preferredKbps,
  }) {
    final opts = video.audioOptions.where((a) => a.format == format).toList();
    if (opts.isEmpty) return 192;
    if (preferredKbps != null && opts.any((a) => a.bitrateKbps == preferredKbps)) {
      return preferredKbps;
    }
    return opts.first.bitrateKbps;
  }

  AudioStreamOption? _currentOption(AnalyzedVideo video) {
    final exact = video.audioOptions.where(
      (a) => a.format == _selectedFormat && a.bitrateKbps == _selectedBitrateKbps,
    );
    if (exact.isNotEmpty) return exact.first;
    final byFmt = video.audioOptions.where((a) => a.format == _selectedFormat);
    if (byFmt.isNotEmpty) return byFmt.first;
    return video.audioOptions.isNotEmpty ? video.audioOptions.first : null;
  }

  Future<void> _downloadAudio(
    AnalyzedVideo video,
    AudioStreamOption option,
  ) async {
    final proceed = await confirmDuplicateIfAny(
      context,
      ref,
      pageUrl: video.url,
      mediaKind: 'audio',
      qualityLabel: option.qualityLabel,
      format: option.format,
    );
    if (!proceed || !mounted) return;

    await ref.read(downloadsProvider.notifier).enqueueAudio(video, option);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Queued ${option.format} (${option.qualityLabel}) download'),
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
    final audioHistory = ref
        .watch(downloadsProvider)
        .where((d) => d.isAudio && d.status == DownloadStatus.completed)
        .toList();

    if (video != null) {
      _syncDefaults(video);
    }

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Text(
                'Audio & Song Downloader',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'MP3 (64–320 kbps with artwork), native M4A & OPUS',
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
                  icon: Icons.headphones_rounded,
                  title: 'No Track Analyzed',
                  subtitle:
                      'Paste a song or video URL above to extract MP3, M4A, and OPUS audio options.',
                )
              else
                _buildAudioConfigurator(context, video),
              const SizedBox(height: 24),
              Text(
                'Audio Download History',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 10),
              if (audioHistory.isEmpty)
                const EmptyStateCard(
                  icon: Icons.library_music_outlined,
                  title: 'No Downloaded Songs Yet',
                  subtitle: 'Completed MP3, M4A, and OPUS tracks will appear here.',
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: audioHistory.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final item = audioHistory[idx];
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

  Widget _buildAudioConfigurator(BuildContext context, AnalyzedVideo video) {
    final c = context.ytColors;
    final availableFormats = video.audioOptions.map((a) => a.format).toSet();
    final optionsForFmt =
        video.audioOptions.where((a) => a.format == _selectedFormat).toList();
    final selectedOpt = _currentOption(video);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: 82,
                    height: 82,
                    color: c.softSurface,
                    child: video.thumbnailUrl.isNotEmpty
                        ? Image.network(
                            video.thumbnailUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                Icon(Icons.music_note_rounded, size: 32, color: c.muted),
                          )
                        : Icon(Icons.music_note_rounded, size: 32, color: c.muted),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        video.uploader,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: c.muted),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Duration: ${Formatters.duration(video.durationSeconds)}',
                        style: TextStyle(fontSize: 12, color: c.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Audio Format',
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
              children: ['MP3', 'M4A', 'OPUS'].map((fmt) {
                final available = availableFormats.contains(fmt);
                final selected = available && _selectedFormat == fmt;
                return ChoiceChip(
                  label: Text(fmt == 'OPUS' ? 'OPUS (WebM)' : fmt),
                  selected: selected,
                  onSelected: available
                      ? (_) {
                          setState(() {
                            _selectedFormat = fmt;
                            _selectedBitrateKbps =
                                _pickBestBitrateForFormat(video, fmt);
                          });
                        }
                      : null,
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            Text(
              'Audio Quality / Bitrate',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 8),
            if (optionsForFmt.isEmpty)
              Text(
                'No audio streams found for $_selectedFormat.',
                style: TextStyle(fontSize: 13, color: c.muted),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: optionsForFmt.map((opt) {
                  final selected = selectedOpt == opt;
                  return ChoiceChip(
                    label: Text(opt.qualityLabel),
                    selected: selected,
                    onSelected: (_) => setState(
                      () => _selectedBitrateKbps = opt.bitrateKbps,
                    ),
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${selectedOpt.format} • ${selectedOpt.qualityLabel}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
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
                    const SizedBox(height: 4),
                    Text(
                      selectedOpt.needsTranscode
                          ? 'Includes ID3 tags & cover art • Source: ${selectedOpt.codec}'
                          : 'Direct native extraction • Codec: ${selectedOpt.codec.toUpperCase()}',
                      style: TextStyle(fontSize: 12, color: c.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => _downloadAudio(video, selectedOpt),
                icon: const Icon(Icons.download_rounded),
                label: Text(
                  'Download ${selectedOpt.format} (${selectedOpt.qualityLabel})',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
