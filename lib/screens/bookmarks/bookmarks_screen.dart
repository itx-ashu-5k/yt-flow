import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../models/library_collection_item.dart';
import '../../providers/analyzer_provider.dart';
import '../../providers/library_collections_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/private_vault_provider.dart';
import '../../widgets/cached_media_thumb.dart';
import '../vault/private_folder_screen.dart';

/// NewPipe Tab 4: Bookmarked Playlists, Channel Subscriptions & 1-tap Private Vault.
class BookmarksScreen extends ConsumerWidget {
  const BookmarksScreen({super.key});

  Future<void> _addBookmarkDialog(BuildContext context, WidgetRef ref) async {
    final urlCtrl = TextEditingController();
    final titleCtrl = TextEditingController();
    String kind = 'playlist';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Bookmark Playlist or Channel'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Playlist'),
                      selected: kind == 'playlist',
                      onSelected: (_) => setLocal(() => kind = 'playlist'),
                    ),
                    ChoiceChip(
                      label: const Text('Channel'),
                      selected: kind == 'channel',
                      onSelected: (_) => setLocal(() => kind = 'channel'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Name (Optional)',
                    hintText: 'e.g. Hindi Hits 🔥',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'YouTube URL',
                    hintText: 'https://youtube.com/playlist?list=...',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      final url = urlCtrl.text.trim();
      final title = titleCtrl.text.trim();
      if (url.isNotEmpty) {
        await ref.read(libraryCollectionsProvider.notifier).toggleItem(
              url: url,
              kind: kind,
              title: title.isEmpty ? (kind == 'channel' ? 'Channel' : 'Playlist') : title,
              uploader: 'YouTube',
            );
      }
    }
    urlCtrl.dispose();
    titleCtrl.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.ytColors;
    final items = ref.watch(libraryCollectionsProvider);
    final vault = ref.watch(privateVaultProvider);
    final playlists = items.where((e) => e.isPlaylist).toList();
    final channels = items.where((e) => e.isChannel).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final hPad = wide ? 24.0 : 12.0;

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 24),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  // Quick 1-Tap Private Vault Card
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: c.accent.withValues(alpha: 0.14),
                        child: Icon(Icons.lock_rounded, color: c.accent),
                      ),
                      title: const Text(
                        'Private Folder (4-Digit PIN)',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        vault.hasPin
                            ? 'PIN Lock active • Tap to unlock hidden files'
                            : 'Tap to set a 4-digit PIN for hidden downloads',
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PrivateFolderScreen(),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Bookmarked Playlists (${playlists.length})',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => _addBookmarkDialog(context, ref),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Add URL'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (playlists.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'No bookmarked playlists yet. Open any YouTube playlist or tap "Add URL" above.',
                        style: TextStyle(fontSize: 13, color: c.muted),
                      ),
                    )
                  else
                    for (final item in playlists) ...[
                      _NewPipeBookmarkRow(
                        item: item,
                        onOpen: () {
                          ref.read(navigationTabProvider.notifier).selectTab(0);
                          ref.read(analyzerProvider.notifier).analyze(item.url);
                        },
                        onDelete: () => ref
                            .read(libraryCollectionsProvider.notifier)
                            .remove(item.url),
                      ),
                      const SizedBox(height: 8),
                    ],
                  const SizedBox(height: 16),
                  Text(
                    'Subscriptions (${channels.length})',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (channels.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        'No subscribed channels yet. Tap Subscribe on any analyzed video or channel.',
                        style: TextStyle(fontSize: 13, color: c.muted),
                      ),
                    )
                  else
                    for (final ch in channels) ...[
                      _NewPipeBookmarkRow(
                        item: ch,
                        onOpen: () {
                          ref.read(navigationTabProvider.notifier).selectTab(0);
                          ref.read(analyzerProvider.notifier).analyze(ch.url);
                        },
                        onDelete: () => ref
                            .read(libraryCollectionsProvider.notifier)
                            .remove(ch.url),
                      ),
                      const SizedBox(height: 8),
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

class _NewPipeBookmarkRow extends StatelessWidget {
  final LibraryCollectionItem item;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  const _NewPipeBookmarkRow({
    required this.item,
    required this.onOpen,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 120,
                height: 68,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      color: c.softSurface,
                      child: CachedMediaThumb(
                        networkUrl: item.thumbnailUrl,
                        fallbackBuilder: (_) => Icon(
                          item.isChannel
                              ? Icons.account_circle_outlined
                              : Icons.playlist_play_rounded,
                          size: 32,
                          color: c.muted,
                        ),
                      ),
                    ),
                    if (item.isPlaylist)
                      Positioned(
                        top: 0,
                        right: 0,
                        bottom: 0,
                        width: 44,
                        child: Container(
                          color: Colors.black.withValues(alpha: 0.72),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.playlist_play_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                              if (item.streamCount > 0)
                                Text(
                                  '${item.streamCount}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                            ],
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
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.uploader,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.muted),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Remove',
              onPressed: onDelete,
              icon: Icon(Icons.drag_handle_rounded, color: c.muted),
            ),
          ],
        ),
      ),
    );
  }
}
