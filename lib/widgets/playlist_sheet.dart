import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../models/media_analysis.dart';
import '../providers/downloads_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/pro_provider.dart';
import '../providers/settings_provider.dart';
import '../screens/settings/pro_upgrade_screen.dart';

/// Batch selection sheet for downloading multiple items from a YouTube playlist.
class PlaylistBatchSheet extends ConsumerStatefulWidget {
  final AnalyzedPlaylist playlist;

  const PlaylistBatchSheet({super.key, required this.playlist});

  @override
  ConsumerState<PlaylistBatchSheet> createState() => _PlaylistBatchSheetState();
}

class _PlaylistBatchSheetState extends ConsumerState<PlaylistBatchSheet> {
  late Set<int> _selectedIndices;
  String _mediaKind = 'video';
  late int _videoRes;
  late String _videoFormat;
  late String _audioFormat;
  late int _audioBitrate;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _selectedIndices = Set<int>.from(
      List.generate(widget.playlist.items.length, (i) => i),
    );
    final s = ref.read(settingsProvider);
    final isPro = ref.read(proProvider).isPro;
    _videoRes = (!isPro && s.defaultVideoResolution >= 1440)
        ? 1080
        : s.defaultVideoResolution;
    _videoFormat = _videoRes >= 1440 ? s.defaultVideoFormat : 'MP4';
    _audioFormat = s.defaultAudioFormat;
    _audioBitrate = s.defaultAudioBitrateKbps;
  }

  void _openProUpgrade() {
    Navigator.of(context).pop();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ProUpgradeScreen()),
    );
  }

  Future<void> _queueSelected() async {
    if (_selectedIndices.isEmpty) return;
    if (!ref.read(proProvider).isPro) {
      _openProUpgrade();
      return;
    }
    setState(() => _submitting = true);
    final chosen = _selectedIndices.toList()..sort();
    final entries = chosen.map((i) => widget.playlist.items[i]).toList();

    await ref.read(downloadsProvider.notifier).enqueuePlaylistBatch(
          items: entries,
          mediaKind: _mediaKind,
          targetResolution: _videoRes,
          videoFormat: _videoFormat,
          audioFormat: _audioFormat,
          audioBitrateKbps: _audioBitrate,
        );

    if (!mounted) return;
    Navigator.of(context).pop();
    ref.read(navigationTabProvider.notifier).selectTab(1);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final isPro = ref.watch(proProvider).isPro;
    final items = widget.playlist.items;
    final allSelected = _selectedIndices.length == items.length && items.isNotEmpty;

    return DraggableScrollableSheet(
      initialChildSize: 0.84,
      minChildSize: 0.55,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollController) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.cardBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.playlist.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${widget.playlist.uploader} • ${items.length} videos loaded',
                          style: TextStyle(fontSize: 12.5, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (allSelected) {
                          _selectedIndices.clear();
                        } else {
                          _selectedIndices = Set<int>.from(
                            List.generate(items.length, (i) => i),
                          );
                        }
                      });
                    },
                    child: Text(allSelected ? 'Deselect All' : 'Select All'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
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
                selected: {_mediaKind},
                onSelectionChanged: (s) => setState(() => _mediaKind = s.first),
              ),
              const SizedBox(height: 10),
              if (_mediaKind == 'video')
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [360, 480, 720, 1080, 1440, 2160].map((res) {
                    final selected = _videoRes == res;
                    final locked = !isPro && res >= 1440;
                    final baseLabel = Formatters.resolutionLabel(res);
                    return ChoiceChip(
                      label: Text(locked ? '$baseLabel 🔒' : baseLabel),
                      selected: selected,
                      onSelected: (_) {
                        if (locked) {
                          _openProUpgrade();
                          return;
                        }
                        setState(() {
                          _videoRes = res;
                          _videoFormat = res >= 1440 ? 'WebM' : 'MP4';
                        });
                      },
                    );
                  }).toList(),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final fmt in ['MP3', 'M4A', 'OPUS'])
                      ChoiceChip(
                        label: Text(fmt),
                        selected: _audioFormat == fmt,
                        onSelected: (_) => setState(() => _audioFormat = fmt),
                      ),
                    if (_audioFormat == 'MP3')
                      for (final kbps in AppConstants.mp3BitratesKbps)
                        ChoiceChip(
                          label: Text('$kbps kbps'),
                          selected: _audioBitrate == kbps,
                          onSelected: (_) => setState(() => _audioBitrate = kbps),
                        ),
                  ],
                ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.separated(
                  controller: scrollController,
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final entry = items[index];
                    final checked = _selectedIndices.contains(index);
                    return CheckboxListTile(
                      value: checked,
                      onChanged: (val) {
                        setState(() {
                          if (val == true) {
                            _selectedIndices.add(index);
                          } else {
                            _selectedIndices.remove(index);
                          }
                        });
                      },
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: c.cardBorder),
                      ),
                      tileColor: c.softSurface,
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
                        '${entry.uploader} • ${Formatters.duration(entry.durationSeconds)}',
                        style: TextStyle(fontSize: 12, color: c.muted),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _submitting || _selectedIndices.isEmpty
                    ? null
                    : _queueSelected,
                icon: Icon(isPro ? Icons.download_rounded : Icons.workspace_premium_rounded),
                label: Text(
                  isPro
                      ? 'Download ${_selectedIndices.length} Selected (${_mediaKind == 'video' ? '${Formatters.resolutionLabel(_videoRes)} $_videoFormat' : _audioFormat})'
                      : 'Unlock Pro to Download (${_selectedIndices.length} Selected)',
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
