/// Represents a locally bookmarked YouTube playlist or subscribed creator channel
/// stored without requiring Google sign-in (NewPipe style).
class LibraryCollectionItem {
  final String url;
  final String kind; // 'playlist' or 'channel'
  final String title;
  final String uploader;
  final String thumbnailUrl;
  final int streamCount;
  final int addedAtMs;

  const LibraryCollectionItem({
    required this.url,
    required this.kind,
    required this.title,
    required this.uploader,
    required this.thumbnailUrl,
    required this.streamCount,
    required this.addedAtMs,
  });

  bool get isPlaylist => kind == 'playlist';
  bool get isChannel => kind == 'channel';

  Map<String, dynamic> toDbMap() => {
        'url': url,
        'kind': kind,
        'title': title,
        'uploader': uploader,
        'thumbnail_url': thumbnailUrl,
        'stream_count': streamCount,
        'added_at_ms': addedAtMs,
      };

  factory LibraryCollectionItem.fromDbMap(Map<String, dynamic> m) {
    return LibraryCollectionItem(
      url: '${m['url'] ?? ''}',
      kind: '${m['kind'] ?? 'playlist'}',
      title: '${m['title'] ?? 'Collection'}',
      uploader: '${m['uploader'] ?? 'YT Flow'}',
      thumbnailUrl: '${m['thumbnail_url'] ?? ''}',
      streamCount: (m['stream_count'] as num?)?.toInt() ?? 0,
      addedAtMs: (m['added_at_ms'] as num?)?.toInt() ?? 0,
    );
  }
}
