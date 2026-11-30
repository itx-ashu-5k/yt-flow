/// Extracted video stream option ready for download & optional muxing.
class VideoStreamOption {
  final int resolution;
  final String qualityLabel;
  final String format; // "MP4" or "WebM"
  final String codec;
  final int fps;
  final int bitrateBps;
  final int estimatedBytes;
  final bool isEstimatedSize;
  final bool needsMuxing;
  final String videoUrl;
  final String audioUrl;
  final int videoItag;
  final int audioItag;

  const VideoStreamOption({
    required this.resolution,
    required this.qualityLabel,
    required this.format,
    required this.codec,
    required this.fps,
    required this.bitrateBps,
    required this.estimatedBytes,
    required this.isEstimatedSize,
    required this.needsMuxing,
    required this.videoUrl,
    required this.audioUrl,
    required this.videoItag,
    required this.audioItag,
  });

  factory VideoStreamOption.fromMap(Map<dynamic, dynamic> map) {
    return VideoStreamOption(
      resolution: (map['resolution'] as num?)?.toInt() ?? 0,
      qualityLabel: (map['qualityLabel'] as String?) ?? 'Unknown',
      format: (map['format'] as String?) ?? 'MP4',
      codec: (map['codec'] as String?) ?? 'h264',
      fps: (map['fps'] as num?)?.toInt() ?? 30,
      bitrateBps: (map['bitrateBps'] as num?)?.toInt() ?? 0,
      estimatedBytes: (map['estimatedBytes'] as num?)?.toInt() ?? 0,
      isEstimatedSize: (map['isEstimatedSize'] as bool?) ?? true,
      needsMuxing: (map['needsMuxing'] as bool?) ?? false,
      videoUrl: (map['videoUrl'] as String?) ?? '',
      audioUrl: (map['audioUrl'] as String?) ?? '',
      videoItag: (map['videoItag'] as num?)?.toInt() ?? -1,
      audioItag: (map['audioItag'] as num?)?.toInt() ?? -1,
    );
  }
}

/// Extracted audio stream option supporting MP3, M4A, and OPUS.
class AudioStreamOption {
  final String format; // "MP3", "M4A", "OPUS"
  final int bitrateKbps;
  final String qualityLabel;
  final String codec;
  final int estimatedBytes;
  final bool isEstimatedSize;
  final bool needsTranscode;
  final String audioUrl;
  final int audioItag;
  final String sourceMime;

  const AudioStreamOption({
    required this.format,
    required this.bitrateKbps,
    required this.qualityLabel,
    required this.codec,
    required this.estimatedBytes,
    required this.isEstimatedSize,
    required this.needsTranscode,
    required this.audioUrl,
    required this.audioItag,
    required this.sourceMime,
  });

  factory AudioStreamOption.fromMap(Map<dynamic, dynamic> map) {
    return AudioStreamOption(
      format: (map['format'] as String?) ?? 'MP3',
      bitrateKbps: (map['bitrateKbps'] as num?)?.toInt() ?? 192,
      qualityLabel: (map['qualityLabel'] as String?) ?? '192 kbps',
      codec: (map['codec'] as String?) ?? 'mp3',
      estimatedBytes: (map['estimatedBytes'] as num?)?.toInt() ?? 0,
      isEstimatedSize: (map['isEstimatedSize'] as bool?) ?? true,
      needsTranscode: (map['needsTranscode'] as bool?) ?? false,
      audioUrl: (map['audioUrl'] as String?) ?? '',
      audioItag: (map['audioItag'] as num?)?.toInt() ?? -1,
      sourceMime: (map['sourceMime'] as String?) ?? 'audio/mp4',
    );
  }
}

/// Full analyzed metadata and stream options for a single media entry.
class AnalyzedVideo {
  final String id;
  final String title;
  final String url;
  final String uploader;
  final int durationSeconds;
  final String thumbnailUrl;
  final int viewCount;
  final List<VideoStreamOption> videoOptions;
  final List<AudioStreamOption> audioOptions;

  const AnalyzedVideo({
    required this.id,
    required this.title,
    required this.url,
    required this.uploader,
    required this.durationSeconds,
    required this.thumbnailUrl,
    required this.viewCount,
    required this.videoOptions,
    required this.audioOptions,
  });

  factory AnalyzedVideo.fromMap(Map<dynamic, dynamic> map) {
    final rawVideos = (map['videoOptions'] as List?) ?? const [];
    final rawAudios = (map['audioOptions'] as List?) ?? const [];
    return AnalyzedVideo(
      id: (map['id'] as String?) ?? '',
      title: (map['title'] as String?) ?? 'Untitled Video',
      url: (map['url'] as String?) ?? '',
      uploader: (map['uploader'] as String?) ?? 'Unknown',
      durationSeconds: (map['durationSeconds'] as num?)?.toInt() ?? 0,
      thumbnailUrl: (map['thumbnailUrl'] as String?) ?? '',
      viewCount: (map['viewCount'] as num?)?.toInt() ?? 0,
      videoOptions: rawVideos
          .whereType<Map<dynamic, dynamic>>()
          .map(VideoStreamOption.fromMap)
          .toList(),
      audioOptions: rawAudios
          .whereType<Map<dynamic, dynamic>>()
          .map(AudioStreamOption.fromMap)
          .toList(),
    );
  }
}

/// Item returned by in-app YouTube search or playlist extraction.
class MediaListEntry {
  final String itemType; // "video" or "playlist"
  final String title;
  final String url;
  final String uploader;
  final int durationSeconds;
  final String thumbnailUrl;
  final int viewCount;
  final int streamCount;

  const MediaListEntry({
    required this.itemType,
    required this.title,
    required this.url,
    required this.uploader,
    required this.durationSeconds,
    required this.thumbnailUrl,
    this.viewCount = 0,
    this.streamCount = 0,
  });

  factory MediaListEntry.fromMap(Map<dynamic, dynamic> map) {
    return MediaListEntry(
      itemType: (map['itemType'] as String?) ?? 'video',
      title: (map['title'] as String?) ?? 'Untitled',
      url: (map['url'] as String?) ?? '',
      uploader: (map['uploader'] as String?) ?? 'Unknown',
      durationSeconds: (map['durationSeconds'] as num?)?.toInt() ?? 0,
      thumbnailUrl: (map['thumbnailUrl'] as String?) ?? '',
      viewCount: (map['viewCount'] as num?)?.toInt() ?? 0,
      streamCount: (map['streamCount'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Extracted YouTube playlist with child video items for batch download.
class AnalyzedPlaylist {
  final String title;
  final String url;
  final String uploader;
  final String thumbnailUrl;
  final int streamCount;
  final List<MediaListEntry> items;

  const AnalyzedPlaylist({
    required this.title,
    required this.url,
    required this.uploader,
    required this.thumbnailUrl,
    required this.streamCount,
    required this.items,
  });

  factory AnalyzedPlaylist.fromMap(Map<dynamic, dynamic> map) {
    final rawItems = (map['items'] as List?) ?? const [];
    return AnalyzedPlaylist(
      title: (map['title'] as String?) ?? 'Playlist',
      url: (map['url'] as String?) ?? '',
      uploader: (map['uploader'] as String?) ?? 'Playlist',
      thumbnailUrl: (map['thumbnailUrl'] as String?) ?? '',
      streamCount: (map['streamCount'] as num?)?.toInt() ?? rawItems.length,
      items: rawItems
          .whereType<Map<dynamic, dynamic>>()
          .map(MediaListEntry.fromMap)
          .toList(),
    );
  }
}
