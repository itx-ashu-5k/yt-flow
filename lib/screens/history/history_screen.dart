import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/download_item.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/media_player_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/delete_download_dialog.dart';
import '../../widgets/download_item_tile.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/image_preview_dialog.dart';
import '../../widgets/vault_pin_dialogs.dart';
import '../vault/private_folder_screen.dart';

enum _HistoryFilter { all, videos, audio, images, files }

/// Tab 3: Completed Video, Audio & Image History with search, media filter, Open/Share/Delete.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  _HistoryFilter _filter = _HistoryFilter.all;
  String _searchQuery = '';
  StorageInfo? _storageInfo;

  @override
  void initState() {
    super.initState();
    _refreshStorage();
  }

  Future<void> _refreshStorage() async {
    try {
      final info = await NativeBridge.instance.getStorageInfo();
      if (mounted) setState(() => _storageInfo = info);
    } catch (_) {}
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Download History'),
        content: const Text(
          'Remove all completed entries from the History list? Saved files on your device storage will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(downloadsProvider.notifier).clearCompletedHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final notifier = ref.read(downloadsProvider.notifier);
    final completed = ref
        .watch(downloadsProvider)
        .where((e) => !e.isPrivate && e.status == DownloadStatus.completed)
        .toList();

    final videoCount = completed.where((e) => e.isVideo).length;
    final audioCount = completed.where((e) => e.isAudio).length;
    final imageCount = completed.where((e) => e.isImage).length;
    final fileCount = completed.where((e) => e.isDocument).length;
    final totalBytes = completed.fold<int>(0, (sum, e) => sum + e.totalBytes);

    final filtered = completed.where((item) {
      if (_filter == _HistoryFilter.videos && !item.isVideo) return false;
      if (_filter == _HistoryFilter.audio && !item.isAudio) return false;
      if (_filter == _HistoryFilter.images && !item.isImage) return false;
      if (_filter == _HistoryFilter.files && !item.isDocument) return false;
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        return item.title.toLowerCase().contains(q) ||
            item.uploader.toLowerCase().contains(q) ||
            item.format.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'History',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${completed.length} saved • ${Formatters.bytes(totalBytes)} total',
                          style: TextStyle(fontSize: 13, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton.outlined(
                    tooltip: 'Private Folder',
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const PrivateFolderScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.lock_outline_rounded, size: 19),
                  ),
                  if (completed.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      tooltip: 'Clear history',
                      onPressed: _confirmClearHistory,
                      icon: const Icon(Icons.cleaning_services_rounded, size: 19),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              _HistorySummaryBanner(
                completedCount: completed.length,
                totalBytes: totalBytes,
                freeBytes: _storageInfo?.freeBytes ?? 0,
              ),
              const SizedBox(height: 12),
              TextField(
                onChanged: (val) => setState(() => _searchQuery = val),
                decoration: InputDecoration(
                  hintText: 'Search downloaded videos, songs & photos...',
                  prefixIcon: Icon(Icons.search_rounded, color: c.muted),
                ),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: Text('All (${completed.length})'),
                      selected: _filter == _HistoryFilter.all,
                      onSelected: (_) =>
                          setState(() => _filter = _HistoryFilter.all),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Videos ($videoCount)'),
                      selected: _filter == _HistoryFilter.videos,
                      onSelected: (_) =>
                          setState(() => _filter = _HistoryFilter.videos),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Audio ($audioCount)'),
                      selected: _filter == _HistoryFilter.audio,
                      onSelected: (_) =>
                          setState(() => _filter = _HistoryFilter.audio),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Images ($imageCount)'),
                      selected: _filter == _HistoryFilter.images,
                      onSelected: (_) =>
                          setState(() => _filter = _HistoryFilter.images),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Files ($fileCount)'),
                      selected: _filter == _HistoryFilter.files,
                      onSelected: (_) =>
                          setState(() => _filter = _HistoryFilter.files),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (filtered.isEmpty)
                EmptyStateCard(
                  icon: Icons.history_rounded,
                  title: completed.isEmpty
                      ? 'No Download History Yet'
                      : 'No Matching History Items',
                  subtitle: completed.isEmpty
                      ? 'Completed videos, reels, photos, and MP3/M4A/OPUS songs will appear here.'
                      : 'Try clearing your search or changing the media filter.',
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final item = filtered[idx];
                    return DownloadItemTile(
                      item: item,
                      onOpen: () async {
                        if (item.isDocument) {
                          final opened = await NativeBridge.instance
                              .openFile(item.savedUri, item.mimeType);
                          if (!opened && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'No app found to open this file, or file was moved.',
                                ),
                              ),
                            );
                          }
                          return;
                        }
                        if (item.isImage) {
                          await showDownloadedImagePreview(context, ref, item);
                          return;
                        }
                        final ok = await ref
                            .read(mediaPlayerProvider.notifier)
                            .openItem(item, completed);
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
                      onShare: () => notifier.shareItem(item),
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
}

class _HistorySummaryBanner extends StatelessWidget {
  final int completedCount;
  final int totalBytes;
  final int freeBytes;

  const _HistorySummaryBanner({
    required this.completedCount,
    required this.totalBytes,
    required this.freeBytes,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Card(
      color: c.heroBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: c.heroBorder, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.sd_storage_outlined,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$completedCount Media File${completedCount == 1 ? '' : 's'} Saved',
                    style: TextStyle(
                      color: c.heroForeground,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'YT Flow Total: ${Formatters.bytes(totalBytes)}${freeBytes > 0 ? ' • Device Free: ${Formatters.bytes(freeBytes)}' : ''}',
                    style: TextStyle(
                      color: c.heroForeground.withValues(alpha: 0.78),
                      fontSize: 12,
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
}
