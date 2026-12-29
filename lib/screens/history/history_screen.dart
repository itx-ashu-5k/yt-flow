import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/download_item.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/media_player_provider.dart';
import '../../providers/private_vault_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/cached_media_thumb.dart';
import '../../widgets/delete_download_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/image_preview_dialog.dart';
import '../../widgets/vault_pin_dialogs.dart';
import '../vault/private_folder_screen.dart';

enum _FilesCategory { all, videos, music, photos }

/// Alias for clarity across navigation & tests.
typedef FilesScreen = HistoryScreen;

/// Tab 3: Category-aligned Files browser for downloaded Videos, Music & Photos.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  _FilesCategory _category = _FilesCategory.all;
  String _searchQuery = '';
  StorageInfo? _storageInfo;
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};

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

  void _toggleSelectionMode({String? initialId}) {
    setState(() {
      if (initialId != null) {
        _selectionMode = true;
        if (_selectedIds.contains(initialId)) {
          _selectedIds.remove(initialId);
          if (_selectedIds.isEmpty) _selectionMode = false;
        } else {
          _selectedIds.add(initialId);
        }
      } else {
        _selectionMode = !_selectionMode;
        if (!_selectionMode) _selectedIds.clear();
      }
    });
  }

  Future<void> _batchHideSelected(List<DownloadItem> items) async {
    if (items.isEmpty) return;
    var status = ref.read(privateVaultProvider);
    if (!status.hasPin) {
      status = await ref.read(privateVaultProvider.notifier).refresh();
    }
    if (!status.hasPin && mounted) {
      final setupOk = await showVaultSetupPinDialog(context, ref);
      if (!setupOk) return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hide Selected Files?'),
        content: Text(
          'Move ${items.length} file${items.length == 1 ? '' : 's'} into your 4-digit PIN-locked Private Folder?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.lock_rounded, size: 17),
            label: const Text('Hide All'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final notifier = ref.read(downloadsProvider.notifier);
    final activeId = ref.read(mediaPlayerProvider).currentItem?.id;
    int moved = 0;
    for (final item in items) {
      if (activeId == item.id) {
        await ref.read(mediaPlayerProvider.notifier).close();
      }
      try {
        await notifier.movePublicItemToPrivate(item);
        moved++;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Moved $moved file${moved == 1 ? '' : 's'} to Private Folder',
        ),
      ),
    );
  }

  Future<void> _batchDeleteSelected(List<DownloadItem> items) async {
    if (items.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Selected Files?'),
        content: Text(
          'Delete ${items.length} selected file${items.length == 1 ? '' : 's'} from YT Flow and device storage?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final notifier = ref.read(downloadsProvider.notifier);
    final activeId = ref.read(mediaPlayerProvider).currentItem?.id;
    for (final item in items) {
      if (activeId == item.id) {
        await ref.read(mediaPlayerProvider.notifier).close();
      }
      await notifier.deleteItem(item, deleteFromDevice: true);
    }
    if (!mounted) return;
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  Future<void> _confirmClearFiles() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Files List'),
        content: const Text(
          'Remove all completed entries from the Files list? Saved files on your device storage will not be deleted.',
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

  Future<void> _openMediaItem(
    DownloadItem item,
    List<DownloadItem> playlistPool,
  ) async {
    if (item.isImage) {
      await showDownloadedImagePreview(context, ref, item);
      return;
    }
    final ok = await ref
        .read(mediaPlayerProvider.notifier)
        .openItem(item, playlistPool);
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
    final c = context.ytColors;
    final notifier = ref.read(downloadsProvider.notifier);
    final completed = ref
        .watch(downloadsProvider)
        .where((e) => !e.isPrivate && e.status == DownloadStatus.completed)
        .toList();

    final query = _searchQuery.trim().toLowerCase();
    final searched = query.isEmpty
        ? completed
        : completed.where((item) {
            return item.title.toLowerCase().contains(query) ||
                item.uploader.toLowerCase().contains(query) ||
                item.format.toLowerCase().contains(query);
          }).toList();

    final videos = searched.where((e) => e.isVideo).toList();
    final music = searched.where((e) => e.isAudio).toList();
    final photos = searched.where((e) => e.isImage).toList();

    final totalVideoCount = completed.where((e) => e.isVideo).length;
    final totalMusicCount = completed.where((e) => e.isAudio).length;
    final totalPhotoCount = completed.where((e) => e.isImage).length;
    final totalBytes = completed.fold<int>(0, (sum, e) => sum + e.totalBytes);

    final hasVisible = switch (_category) {
      _FilesCategory.all => searched.isNotEmpty,
      _FilesCategory.videos => videos.isNotEmpty,
      _FilesCategory.music => music.isNotEmpty,
      _FilesCategory.photos => photos.isNotEmpty,
    };

    final isWindowsDesktop =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final wide = maxWidth >= 760;
        final videoCols = maxWidth >= 1180 ? 3 : (wide ? 2 : 1);
        final photoCols = maxWidth >= 1180 ? 5 : (wide ? 3 : 2);

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                wide ? 28 : 16,
                wide ? 18 : 12,
                wide ? 28 : 16,
                28,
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
                              'Files',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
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
                      if (isWindowsDesktop) ...[
                        IconButton.outlined(
                          tooltip: 'Open Downloads Folder',
                          onPressed: () =>
                              NativeBridge.instance.revealInExplorer(''),
                          icon: const Icon(Icons.folder_open_rounded, size: 19),
                        ),
                        const SizedBox(width: 8),
                      ],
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
                          tooltip: _selectionMode ? 'Done selecting' : 'Select files',
                          onPressed: () => _toggleSelectionMode(),
                          icon: Icon(
                            _selectionMode
                                ? Icons.close_rounded
                                : Icons.checklist_rounded,
                            size: 19,
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.outlined(
                          tooltip: 'Clear history',
                          onPressed: _confirmClearFiles,
                          icon: const Icon(
                            Icons.cleaning_services_rounded,
                            size: 19,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_selectionMode) ...[
                    const SizedBox(height: 10),
                    Builder(
                      builder: (ctx) {
                        final visiblePool = switch (_category) {
                          _FilesCategory.all => searched,
                          _FilesCategory.videos => videos,
                          _FilesCategory.music => music,
                          _FilesCategory.photos => photos,
                        };
                        final selectedItems = completed
                            .where((e) => _selectedIds.contains(e.id))
                            .toList();
                        final allVisibleSelected = visiblePool.isNotEmpty &&
                            visiblePool.every((e) => _selectedIds.contains(e.id));
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '${selectedItems.length} selected',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: c.ink,
                                  ),
                                ),
                                TextButton(
                                  onPressed: () {
                                    setState(() {
                                      if (allVisibleSelected) {
                                        for (final e in visiblePool) {
                                          _selectedIds.remove(e.id);
                                        }
                                      } else {
                                        for (final e in visiblePool) {
                                          _selectedIds.add(e.id);
                                        }
                                      }
                                    });
                                  },
                                  child: Text(
                                    allVisibleSelected ? 'Deselect All' : 'Select All',
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: selectedItems.isEmpty
                                      ? null
                                      : () => _batchHideSelected(selectedItems),
                                  icon: const Icon(Icons.lock_outline_rounded, size: 16),
                                  label: const Text('Hide'),
                                ),
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: c.danger,
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed: selectedItems.isEmpty
                                      ? null
                                      : () => _batchDeleteSelected(selectedItems),
                                  icon: const Icon(Icons.delete_outline_rounded, size: 16),
                                  label: const Text('Delete'),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  _FilesSummaryBanner(
                    completedCount: completed.length,
                    totalBytes: totalBytes,
                    freeBytes: _storageInfo?.freeBytes ?? 0,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    onChanged: (val) => setState(() => _searchQuery = val),
                    decoration: InputDecoration(
                      hintText: 'Search downloaded videos, music & photos...',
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
                          selected: _category == _FilesCategory.all,
                          onSelected: (_) =>
                              setState(() => _category = _FilesCategory.all),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Videos ($totalVideoCount)'),
                          selected: _category == _FilesCategory.videos,
                          onSelected: (_) =>
                              setState(() => _category = _FilesCategory.videos),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Music ($totalMusicCount)'),
                          selected: _category == _FilesCategory.music,
                          onSelected: (_) =>
                              setState(() => _category = _FilesCategory.music),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Photos ($totalPhotoCount)'),
                          selected: _category == _FilesCategory.photos,
                          onSelected: (_) =>
                              setState(() => _category = _FilesCategory.photos),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (!hasVisible)
                    EmptyStateCard(
                      icon: Icons.folder_open_rounded,
                      title: completed.isEmpty
                          ? 'No Downloaded Files Yet'
                          : 'No Matching Files Found',
                      subtitle: completed.isEmpty
                          ? 'Downloaded videos, songs, and photos will be organized neatly here by category.'
                          : 'Try clearing your search or choosing another category.',
                    )
                  else ...[
                    if ((_category == _FilesCategory.all ||
                            _category == _FilesCategory.videos) &&
                        videos.isNotEmpty) ...[
                      _CategorySectionHeader(
                        icon: Icons.movie_rounded,
                        title: 'Videos',
                        count: videos.length,
                        actionLabel:
                            _category == _FilesCategory.all && videos.length > 3
                                ? 'See all'
                                : null,
                        onAction: () =>
                            setState(() => _category = _FilesCategory.videos),
                      ),
                      const SizedBox(height: 10),
                      if (videoCols > 1)
                        LayoutBuilder(
                          builder: (context, gridConstraints) {
                            const spacing = 14.0;
                            final visibleVideos = (_category == _FilesCategory.all
                                    ? videos.take(6)
                                    : videos)
                                .toList();
                            final itemWidth = (gridConstraints.maxWidth -
                                    spacing * (videoCols - 1)) /
                                videoCols;
                            return Wrap(
                              spacing: spacing,
                              runSpacing: spacing,
                              children: [
                                for (final item in visibleVideos)
                                  SizedBox(
                                    width: itemWidth,
                                    child: _VideoFileCard(
                                      item: item,
                                      selectionMode: _selectionMode,
                                      selected: _selectedIds.contains(item.id),
                                      onLongPress: () =>
                                          _toggleSelectionMode(initialId: item.id),
                                      onOpen: () => _selectionMode
                                          ? _toggleSelectionMode(initialId: item.id)
                                          : _openMediaItem(item, completed),
                                      onHide: () =>
                                          confirmAndHideDownloadToPrivate(
                                        context,
                                        ref,
                                        item,
                                      ),
                                      onShare: () => notifier.shareItem(item),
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
                        ...((_category == _FilesCategory.all
                                ? videos.take(4)
                                : videos)
                            .map(
                          (item) => Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _VideoFileCard(
                              item: item,
                              selectionMode: _selectionMode,
                              selected: _selectedIds.contains(item.id),
                              onLongPress: () =>
                                  _toggleSelectionMode(initialId: item.id),
                              onOpen: () => _selectionMode
                                  ? _toggleSelectionMode(initialId: item.id)
                                  : _openMediaItem(item, completed),
                              onHide: () => confirmAndHideDownloadToPrivate(
                                context,
                                ref,
                                item,
                              ),
                              onShare: () => notifier.shareItem(item),
                              onDelete: () =>
                                  confirmAndDeleteDownload(context, ref, item),
                            ),
                          ),
                        )),
                      if (_category == _FilesCategory.all &&
                          (music.isNotEmpty || photos.isNotEmpty))
                        const SizedBox(height: 10),
                    ],
                    if ((_category == _FilesCategory.all ||
                            _category == _FilesCategory.music) &&
                        music.isNotEmpty) ...[
                      _CategorySectionHeader(
                        icon: Icons.headphones_rounded,
                        title: 'Music',
                        count: music.length,
                        primaryButtonLabel: 'Play All',
                        onPrimaryButton: () =>
                            _openMediaItem(music.first, completed),
                        actionLabel:
                            _category == _FilesCategory.all && music.length > 4
                                ? 'See all'
                                : null,
                        onAction: () =>
                            setState(() => _category = _FilesCategory.music),
                      ),
                      const SizedBox(height: 10),
                      ...((_category == _FilesCategory.all
                              ? music.take(5)
                              : music)
                          .map(
                        (item) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _MusicTrackTile(
                            item: item,
                            selectionMode: _selectionMode,
                            selected: _selectedIds.contains(item.id),
                            onLongPress: () =>
                                _toggleSelectionMode(initialId: item.id),
                            onPlay: () => _selectionMode
                                ? _toggleSelectionMode(initialId: item.id)
                                : _openMediaItem(item, completed),
                            onHide: () => confirmAndHideDownloadToPrivate(
                              context,
                              ref,
                              item,
                            ),
                            onShare: () => notifier.shareItem(item),
                            onDelete: () =>
                                confirmAndDeleteDownload(context, ref, item),
                          ),
                        ),
                      )),
                      if (_category == _FilesCategory.all && photos.isNotEmpty)
                        const SizedBox(height: 10),
                    ],
                    if ((_category == _FilesCategory.all ||
                            _category == _FilesCategory.photos) &&
                        photos.isNotEmpty) ...[
                      _CategorySectionHeader(
                        icon: Icons.photo_library_rounded,
                        title: 'Photos',
                        count: photos.length,
                        actionLabel:
                            _category == _FilesCategory.all && photos.length > 4
                                ? 'See all'
                                : null,
                        onAction: () =>
                            setState(() => _category = _FilesCategory.photos),
                      ),
                      const SizedBox(height: 10),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _category == _FilesCategory.all
                            ? (photos.length > (wide ? 10 : 6)
                                ? (wide ? 10 : 6)
                                : photos.length)
                            : photos.length,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: photoCols,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.76,
                        ),
                        itemBuilder: (ctx, idx) {
                          final item = photos[idx];
                          return _PhotoGridTile(
                            item: item,
                            selectionMode: _selectionMode,
                            selected: _selectedIds.contains(item.id),
                            onLongPress: () =>
                                _toggleSelectionMode(initialId: item.id),
                            onOpen: () => _selectionMode
                                ? _toggleSelectionMode(initialId: item.id)
                                : _openMediaItem(item, completed),
                            onHide: () => confirmAndHideDownloadToPrivate(
                              context,
                              ref,
                              item,
                            ),
                            onShare: () => notifier.shareItem(item),
                            onDelete: () =>
                                confirmAndDeleteDownload(context, ref, item),
                          );
                        },
                      ),
                    ],
                  ],
                ]),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FilesSummaryBanner extends StatelessWidget {
  final int completedCount;
  final int totalBytes;
  final int freeBytes;

  const _FilesSummaryBanner({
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
        padding: const EdgeInsets.all(15),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: c.heroForeground.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.folder_copy_rounded,
                color: c.heroForeground,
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
                    'YT Flow Total: ${Formatters.bytes(totalBytes)}${freeBytes > 0 ? ' • Free: ${Formatters.bytes(freeBytes)}' : ''}',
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

class _CategorySectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final int count;
  final String? primaryButtonLabel;
  final VoidCallback? onPrimaryButton;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _CategorySectionHeader({
    required this.icon,
    required this.title,
    required this.count,
    this.primaryButtonLabel,
    this.onPrimaryButton,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Row(
      children: [
        Icon(icon, size: 19, color: c.accent),
        const SizedBox(width: 8),
        Text(
          '$title ($count)',
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
            color: c.ink,
          ),
        ),
        const Spacer(),
        if (primaryButtonLabel != null && onPrimaryButton != null)
          FilledButton.icon(
            onPressed: onPrimaryButton,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            ),
            icon: const Icon(Icons.play_arrow_rounded, size: 17),
            label: Text(
              primaryButtonLabel!,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(width: 6),
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: Text(actionLabel!, style: const TextStyle(fontSize: 12.5)),
          ),
        ],
      ],
    );
  }
}

class _VideoFileCard extends StatelessWidget {
  final DownloadItem item;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onLongPress;
  final VoidCallback onOpen;
  final VoidCallback onHide;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  const _VideoFileCard({
    required this.item,
    this.selectionMode = false,
    this.selected = false,
    this.onLongPress,
    required this.onOpen,
    required this.onHide,
    required this.onShare,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: c.accent, width: 2),
            )
          : null,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onLongPress,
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
                    child: CachedMediaThumb(
                      item: item,
                      fallbackBuilder: (_) => Icon(
                        Icons.movie_rounded,
                        size: 40,
                        color: c.muted,
                      ),
                    ),
                  ),
                  Center(
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                  ),
                  if (selectionMode)
                    Positioned(
                      right: 10,
                      top: 10,
                      child: Icon(
                        selected
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: selected ? c.accent : Colors.white,
                        size: 24,
                      ),
                    ),
                  Positioned(
                    left: 10,
                    bottom: 10,
                    child: _DarkBadge(
                      label: '${item.qualityLabel} • ${item.format}',
                    ),
                  ),
                  if (item.totalBytes > 0)
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: _DarkBadge(label: Formatters.bytes(item.totalBytes)),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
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
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${item.uploader} • ${item.displayPath}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: c.muted),
                  ),
                ],
              ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 2,
                  runSpacing: 0,
                  children: [
                    TextButton.icon(
                      onPressed: onOpen,
                      icon: const Icon(Icons.play_circle_outline_rounded, size: 17),
                      label: const Text('Play'),
                    ),
                    TextButton.icon(
                      onPressed: onHide,
                      icon: const Icon(Icons.lock_outline_rounded, size: 17),
                      label: const Text('Hide'),
                    ),
                    TextButton.icon(
                      onPressed: onShare,
                      icon: const Icon(Icons.share_rounded, size: 17),
                      label: const Text('Share'),
                    ),
                    TextButton.icon(
                      onPressed: onDelete,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 17,
                        color: c.danger,
                      ),
                      label: Text('Delete', style: TextStyle(color: c.danger)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MusicTrackTile extends StatelessWidget {
  final DownloadItem item;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onLongPress;
  final VoidCallback onPlay;
  final VoidCallback onHide;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  const _MusicTrackTile({
    required this.item,
    this.selectionMode = false,
    this.selected = false,
    this.onLongPress,
    required this.onPlay,
    required this.onHide,
    required this.onShare,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Card(
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: c.accent, width: 2),
            )
          : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onPlay,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 6),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: c.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: CachedMediaThumb(
                      item: item,
                      fallbackBuilder: (_) =>
                          Icon(Icons.music_note_rounded, color: c.accent),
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
                          '${item.uploader} • ${item.format} • ${item.qualityLabel}${item.totalBytes > 0 ? ' • ${Formatters.bytes(item.totalBytes)}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: selectionMode ? 'Select' : 'Play',
                    onPressed: onPlay,
                    icon: Icon(
                      selectionMode
                          ? (selected
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded)
                          : Icons.play_circle_filled_rounded,
                      color: selectionMode
                          ? (selected ? c.accent : c.muted)
                          : c.accent,
                      size: 28,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Divider(),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 2,
                  runSpacing: 0,
                  children: [
                    TextButton.icon(
                      onPressed: onHide,
                      icon: const Icon(Icons.lock_outline_rounded, size: 16),
                      label: const Text('Hide'),
                    ),
                    TextButton.icon(
                      onPressed: onShare,
                      icon: const Icon(Icons.share_rounded, size: 16),
                      label: const Text('Share'),
                    ),
                    TextButton.icon(
                      onPressed: onDelete,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 16,
                        color: c.danger,
                      ),
                      label: Text('Delete', style: TextStyle(color: c.danger)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoGridTile extends StatefulWidget {
  final DownloadItem item;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onLongPress;
  final VoidCallback onOpen;
  final VoidCallback onHide;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  const _PhotoGridTile({
    required this.item,
    this.selectionMode = false,
    this.selected = false,
    this.onLongPress,
    required this.onOpen,
    required this.onHide,
    required this.onShare,
    required this.onDelete,
  });

  @override
  State<_PhotoGridTile> createState() => _PhotoGridTileState();
}

class _PhotoGridTileState extends State<_PhotoGridTile> {
  Future<Uint8List?>? _bytesFuture;

  @override
  void initState() {
    super.initState();
    _initBytesFuture();
  }

  @override
  void didUpdateWidget(covariant _PhotoGridTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.savedUri != widget.item.savedUri) {
      _initBytesFuture();
    }
  }

  void _initBytesFuture() {
    final uri = widget.item.savedUri;
    if (uri.isEmpty) {
      _bytesFuture = null;
    } else {
      _bytesFuture = _safeReadMediaBytes(uri);
    }
  }

  Future<Uint8List?> _safeReadMediaBytes(String uri) async {
    try {
      return await NativeBridge.instance.readMediaBytes(uri);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final item = widget.item;
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: widget.selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: c.accent, width: 2),
            )
          : null,
      child: InkWell(
        onTap: widget.onOpen,
        onLongPress: widget.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: c.softSurface,
                    child: _bytesFuture != null
                        ? FutureBuilder<Uint8List?>(
                            future: _bytesFuture,
                            builder: (ctx, snap) {
                              final bytes = snap.data;
                              if (bytes != null && bytes.isNotEmpty) {
                                return Image.memory(bytes, fit: BoxFit.cover);
                              }
                              return _fallbackThumb(c);
                            },
                          )
                        : _fallbackThumb(c),
                  ),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: _DarkBadge(label: item.format),
                  ),
                  if (widget.selectionMode)
                    Positioned(
                      right: 8,
                      top: 8,
                      child: Icon(
                        widget.selected
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: widget.selected ? c.accent : Colors.white,
                        size: 22,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 4),
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  tooltip: 'Hide',
                  onPressed: widget.onHide,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.lock_outline_rounded, size: 17, color: c.muted),
                ),
                IconButton(
                  tooltip: 'Share',
                  onPressed: widget.onShare,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.share_rounded, size: 17, color: c.muted),
                ),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: widget.onDelete,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 17,
                    color: c.danger,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _fallbackThumb(YtFlowColors c) {
    return CachedMediaThumb(
      item: widget.item,
      fallbackBuilder: (_) =>
          Icon(Icons.image_rounded, size: 34, color: c.muted),
    );
  }
}

class _DarkBadge extends StatelessWidget {
  final String label;

  const _DarkBadge({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
