import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/library_collection_item.dart';
import '../services/database_service.dart';

/// Manages locally bookmarked YouTube playlists & channel subscriptions.
class LibraryCollectionsNotifier extends Notifier<List<LibraryCollectionItem>> {
  @override
  List<LibraryCollectionItem> build() {
    _load();
    return const [];
  }

  Future<void> _load() async {
    try {
      final items = await DatabaseService.instance.getAllBookmarks();
      state = items;
    } catch (_) {
      // Ignore in widget tests without sqflite plugin
    }
  }

  bool isSaved(String url) {
    final norm = url.trim();
    return state.any((e) => e.url == norm);
  }

  Future<bool> toggleItem({
    required String url,
    required String kind,
    required String title,
    required String uploader,
    String thumbnailUrl = '',
    int streamCount = 0,
  }) async {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) return false;
    final exists = isSaved(cleanUrl);
    if (exists) {
      await remove(cleanUrl);
      return false;
    }
    final item = LibraryCollectionItem(
      url: cleanUrl,
      kind: kind,
      title: title.trim().isEmpty ? 'Saved $kind' : title.trim(),
      uploader: uploader.trim().isEmpty ? 'YouTube' : uploader.trim(),
      thumbnailUrl: thumbnailUrl.trim(),
      streamCount: streamCount,
      addedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    state = [item, ...state.where((e) => e.url != cleanUrl)];
    try {
      await DatabaseService.instance.upsertBookmark(item);
    } catch (_) {}
    return true;
  }

  Future<void> remove(String url) async {
    final cleanUrl = url.trim();
    state = state.where((e) => e.url != cleanUrl).toList();
    try {
      await DatabaseService.instance.deleteBookmark(cleanUrl);
    } catch (_) {}
  }
}

final libraryCollectionsProvider = NotifierProvider<
    LibraryCollectionsNotifier, List<LibraryCollectionItem>>(
  LibraryCollectionsNotifier.new,
);
