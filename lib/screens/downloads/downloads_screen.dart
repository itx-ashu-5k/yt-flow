import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/download_item.dart';
import '../../providers/downloads_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/delete_download_dialog.dart';
import '../../widgets/download_item_tile.dart';
import '../../widgets/empty_state.dart';

enum _DownloadFilter { all, active, paused, completed, failed }

/// Tab 4: Complete Download Manager with progress, Pause/Resume, Cancel/Retry, and Open/Share/Delete.
class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  _DownloadFilter _filter = _DownloadFilter.all;
  StorageInfo? _storageInfo;

  @override
  void initState() {
    super.initState();
    _refreshStorage();
  }

  Future<void> _refreshStorage() async {
    try {
      final info = await NativeBridge.instance.getStorageInfo();
      if (mounted) {
        setState(() => _storageInfo = info);
      }
    } catch (_) {
      // Ignore in widget test environments
    }
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Finished History'),
        content: const Text(
          'Remove all completed and failed records from the Downloads list? Saved media files on your phone will stay intact.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear History'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(downloadsProvider.notifier).clearFinishedHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final all = ref.watch(downloadsProvider);
    final notifier = ref.read(downloadsProvider.notifier);

    final activeList = all.where((e) => e.status.isActive).toList();
    final pausedList =
        all.where((e) => e.status == DownloadStatus.paused).toList();
    final completedList =
        all.where((e) => e.status == DownloadStatus.completed).toList();
    final failedList =
        all.where((e) => e.status == DownloadStatus.failed).toList();

    final filtered = switch (_filter) {
      _DownloadFilter.all => all,
      _DownloadFilter.active => activeList,
      _DownloadFilter.paused => pausedList,
      _DownloadFilter.completed => completedList,
      _DownloadFilter.failed => failedList,
    };

    final totalSavedBytes =
        completedList.fold<int>(0, (sum, item) => sum + item.totalBytes);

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
                          'Downloads',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${completedList.length} saved • ${Formatters.bytes(totalSavedBytes)} used',
                          style: TextStyle(fontSize: 13, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  if (completedList.isNotEmpty || failedList.isNotEmpty)
                    IconButton.outlined(
                      tooltip: 'Clear finished history',
                      onPressed: _confirmClearHistory,
                      icon: const Icon(Icons.cleaning_services_rounded, size: 19),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _StorageBanner(
                totalSavedBytes: totalSavedBytes,
                freeBytes: _storageInfo?.freeBytes ?? 0,
                completedCount: completedList.length,
              ),
              const SizedBox(height: 14),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _FilterPill(
                      label: 'All (${all.length})',
                      selected: _filter == _DownloadFilter.all,
                      onTap: () => setState(() => _filter = _DownloadFilter.all),
                    ),
                    const SizedBox(width: 8),
                    _FilterPill(
                      label: 'Active (${activeList.length})',
                      selected: _filter == _DownloadFilter.active,
                      onTap: () =>
                          setState(() => _filter = _DownloadFilter.active),
                    ),
                    const SizedBox(width: 8),
                    _FilterPill(
                      label: 'Paused (${pausedList.length})',
                      selected: _filter == _DownloadFilter.paused,
                      onTap: () =>
                          setState(() => _filter = _DownloadFilter.paused),
                    ),
                    const SizedBox(width: 8),
                    _FilterPill(
                      label: 'Completed (${completedList.length})',
                      selected: _filter == _DownloadFilter.completed,
                      onTap: () =>
                          setState(() => _filter = _DownloadFilter.completed),
                    ),
                    const SizedBox(width: 8),
                    _FilterPill(
                      label: 'Failed (${failedList.length})',
                      selected: _filter == _DownloadFilter.failed,
                      onTap: () =>
                          setState(() => _filter = _DownloadFilter.failed),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (filtered.isEmpty)
                EmptyStateCard(
                  icon: Icons.folder_open_rounded,
                  title: 'No ${_filter.name == 'all' ? '' : '${_filter.name} '}Downloads',
                  subtitle: _filter == _DownloadFilter.all
                      ? 'Your active, paused, completed, and failed downloads will show up here.'
                      : 'No items currently match this filter.',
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
                      onPause: () => notifier.pauseDownload(item.id),
                      onResumeOrRetry: () => notifier.resumeOrRetry(item),
                      onCancel: () => notifier.cancelDownload(item.id),
                      onOpen: () async {
                        final ok = await notifier.openItem(item);
                        if (!ok && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Could not open file. It may have been moved or deleted.',
                              ),
                            ),
                          );
                        }
                      },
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

class _StorageBanner extends StatelessWidget {
  final int totalSavedBytes;
  final int freeBytes;
  final int completedCount;

  const _StorageBanner({
    required this.totalSavedBytes,
    required this.freeBytes,
    required this.completedCount,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Card(
      color: c.heroBackground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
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
                    'YT Flow Total: ${Formatters.bytes(totalSavedBytes)}${freeBytes > 0 ? ' • Device Free: ${Formatters.bytes(freeBytes)}' : ''}',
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

class _FilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
    );
  }
}
