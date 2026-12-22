import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/download_item.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/delete_download_dialog.dart';
import '../../widgets/download_item_tile.dart';
import '../../widgets/empty_state.dart';

enum _QueueFilter { all, active, paused, failed }

/// Tab 2: Live Download Queue manager (Active, Paused, Failed with Pause/Resume/Retry).
class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  _QueueFilter _filter = _QueueFilter.all;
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

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final all = ref.watch(downloadsProvider);
    final notifier = ref.read(downloadsProvider.notifier);

    final activeList = all.where((e) => e.status.isActive).toList();
    final pausedList =
        all.where((e) => e.status == DownloadStatus.paused).toList();
    final failedList =
        all.where((e) => e.status == DownloadStatus.failed).toList();
    final queueList = all
        .where((e) =>
            e.status.isActive ||
            e.status == DownloadStatus.paused ||
            e.status == DownloadStatus.failed)
        .toList();
    final completedCount = all
        .where((e) => !e.isPrivate && e.status == DownloadStatus.completed)
        .length;

    final filtered = switch (_filter) {
      _QueueFilter.all => queueList,
      _QueueFilter.active => activeList,
      _QueueFilter.paused => pausedList,
      _QueueFilter.failed => failedList,
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final cols = constraints.maxWidth >= 1040 ? 2 : 1;

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                wide ? 28 : 16,
                wide ? 18 : 12,
                wide ? 28 : 16,
                24,
              ),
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
                              '${activeList.length} active • ${pausedList.length} paused • ${failedList.length} failed',
                              style: TextStyle(fontSize: 13, color: c.muted),
                            ),
                          ],
                        ),
                      ),
                      if (completedCount > 0)
                        OutlinedButton.icon(
                          onPressed: () =>
                              ref.read(navigationTabProvider.notifier).selectTab(2),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          icon: const Icon(Icons.folder_rounded, size: 17),
                          label: Text('Files ($completedCount)'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _QueueStatusBanner(
                    activeCount: activeList.length,
                    completedCount: completedCount,
                    freeBytes: _storageInfo?.freeBytes ?? 0,
                  ),
                  if (activeList.isNotEmpty ||
                      pausedList.isNotEmpty ||
                      failedList.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          if (activeList.isNotEmpty) ...[
                            OutlinedButton.icon(
                              onPressed: () => notifier.pauseAllActive(),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              ),
                              icon: const Icon(
                                Icons.pause_circle_outline_rounded,
                                size: 17,
                              ),
                              label: Text('Pause All (${activeList.length})'),
                            ),
                            const SizedBox(width: 8),
                          ],
                          if (pausedList.isNotEmpty) ...[
                            FilledButton.icon(
                              onPressed: () => notifier.resumeAllPaused(),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              ),
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 17,
                              ),
                              label: Text('Resume All (${pausedList.length})'),
                            ),
                            const SizedBox(width: 8),
                          ],
                          if (failedList.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: () => notifier.retryAllFailed(),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: c.danger,
                                minimumSize: const Size(0, 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              ),
                              icon: const Icon(Icons.refresh_rounded, size: 17),
                              label: Text('Retry Failed (${failedList.length})'),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: Text('All (${queueList.length})'),
                          selected: _filter == _QueueFilter.all,
                          onSelected: (_) =>
                              setState(() => _filter = _QueueFilter.all),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Active (${activeList.length})'),
                          selected: _filter == _QueueFilter.active,
                          onSelected: (_) =>
                              setState(() => _filter = _QueueFilter.active),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Paused (${pausedList.length})'),
                          selected: _filter == _QueueFilter.paused,
                          onSelected: (_) =>
                              setState(() => _filter = _QueueFilter.paused),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Failed (${failedList.length})'),
                          selected: _filter == _QueueFilter.failed,
                          onSelected: (_) =>
                              setState(() => _filter = _QueueFilter.failed),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (filtered.isEmpty)
                    EmptyStateCard(
                      icon: Icons.downloading_rounded,
                      title: 'Download Queue is Empty',
                      subtitle: completedCount > 0
                          ? 'All completed files are saved in your Files tab.'
                          : 'Active, paused, and failed downloads will appear here.',
                      action: completedCount > 0
                          ? OutlinedButton.icon(
                              onPressed: () => ref
                                  .read(navigationTabProvider.notifier)
                                  .selectTab(2),
                              icon: const Icon(Icons.history_rounded, size: 18),
                              label: const Text('Open Files'),
                            )
                          : null,
                    )
                  else if (cols > 1)
                    LayoutBuilder(
                      builder: (context, gridConstraints) {
                        const spacing = 14.0;
                        final itemWidth =
                            (gridConstraints.maxWidth - spacing) / 2;
                        return Wrap(
                          spacing: spacing,
                          runSpacing: 12,
                          children: [
                            for (final item in filtered)
                              SizedBox(
                                width: itemWidth,
                                child: DownloadItemTile(
                                  item: item,
                                  maskSensitiveDetails: item.isPrivate,
                                  onPause: () =>
                                      notifier.pauseDownload(item.id),
                                  onResumeOrRetry: () =>
                                      notifier.resumeOrRetry(item),
                                  onCancel: () =>
                                      notifier.cancelDownload(item.id),
                                  onDelete: () => confirmAndDeleteDownload(
                                    context,
                                    ref,
                                    item,
                                  ),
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
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, idx) {
                        final item = filtered[idx];
                        return DownloadItemTile(
                          item: item,
                          maskSensitiveDetails: item.isPrivate,
                          onPause: () => notifier.pauseDownload(item.id),
                          onResumeOrRetry: () => notifier.resumeOrRetry(item),
                          onCancel: () => notifier.cancelDownload(item.id),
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
      },
    );
  }
}

class _QueueStatusBanner extends StatelessWidget {
  final int activeCount;
  final int completedCount;
  final int freeBytes;

  const _QueueStatusBanner({
    required this.activeCount,
    required this.completedCount,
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
                Icons.cloud_download_outlined,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    activeCount > 0
                        ? '$activeCount Active Background Download${activeCount == 1 ? '' : 's'}'
                        : 'Download Queue Ready',
                    style: TextStyle(
                      color: c.heroForeground,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Completed: $completedCount${freeBytes > 0 ? ' • Free Space: ${Formatters.bytes(freeBytes)}' : ''}',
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
