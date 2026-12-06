/// Selectable language / dubbed audio track for multi-audio YouTube videos.
class AudioTrackOption {
  final String trackKey;
  final String trackId;
  final String label;
  final String languageCode;
  final bool isOriginal;
  final bool isAutoDubbed;
  final String m4aAudioUrl;
  final int m4aAudioItag;
  final int m4aBytes;
  final String opusAudioUrl;
  final int opusAudioItag;
  final int opusBytes;
  final String bestAudioUrl;
  final int bestAudioItag;
  final int bestBytes;

  const AudioTrackOption({
    required this.trackKey,
    required this.trackId,
    required this.label,
    required this.languageCode,
    required this.isOriginal,
    required this.isAutoDubbed,
    required this.m4aAudioUrl,
    required this.m4aAudioItag,
    required this.m4aBytes,
    required this.opusAudioUrl,
    required this.opusAudioItag,
    required this.opusBytes,
    required this.bestAudioUrl,
    required this.bestAudioItag,
    required this.bestBytes,
  });

  factory AudioTrackOption.fromMap(Map<dynamic, dynamic> map) {
    return AudioTrackOption(
      trackKey: (map['trackKey'] as String?) ?? 'default',
      trackId: (map['trackId'] as String?) ?? '',
      label: (map['label'] as String?) ?? 'Original',
      languageCode: (map['languageCode'] as String?) ?? '',
      isOriginal: map['isOriginal'] == true,
      isAutoDubbed: map['isAutoDubbed'] == true,
      m4aAudioUrl: (map['m4aAudioUrl'] as String?) ?? '',
      m4aAudioItag: (map['m4aAudioItag'] as num?)?.toInt() ?? -1,
      m4aBytes: (map['m4aBytes'] as num?)?.toInt() ?? 0,
      opusAudioUrl: (map['opusAudioUrl'] as String?) ?? '',
      opusAudioItag: (map['opusAudioItag'] as num?)?.toInt() ?? -1,
      opusBytes: (map['opusBytes'] as num?)?.toInt() ?? 0,
      bestAudioUrl: (map['bestAudioUrl'] as String?) ?? '',
      bestAudioItag: (map['bestAudioItag'] as num?)?.toInt() ?? -1,
      bestBytes: (map['bestBytes'] as num?)?.toInt() ?? 0,
    );
  }

  String audioUrlForContainer(String format) {
    final upper = format.toUpperCase();
    if (upper == 'WEBM' || upper == 'OPUS') {
      return opusAudioUrl.isNotEmpty ? opusAudioUrl : bestAudioUrl;
    }
    return m4aAudioUrl.isNotEmpty ? m4aAudioUrl : bestAudioUrl;
  }

  int audioItagForContainer(String format) {
    final upper = format.toUpperCase();
    if (upper == 'WEBM' || upper == 'OPUS') {
      return opusAudioItag > 0 ? opusAudioItag : bestAudioItag;
    }
    return m4aAudioItag > 0 ? m4aAudioItag : bestAudioItag;
  }

  int bytesForVideoContainer(String format) {
    if (format.toUpperCase() == 'WEBM' && opusBytes > 0) return opusBytes;
    if (format.toUpperCase() != 'WEBM' && m4aBytes > 0) return m4aBytes;
    return bestBytes;
  }
}

Map<String, String> _parseHeadersMap(dynamic raw) {
  if (raw is! Map) return const {};
  final out = <String, String>{};
  raw.forEach((key, value) {
    final k = key?.toString().trim() ?? '';
    final v = value?.toString().trim() ?? '';
    if (k.isNotEmpty && v.isNotEmpty) {
      out[k] = v;
    }
  });
  return out;
}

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
  final bool isHls;
  final String videoUrl;
  final String audioUrl;
  final int videoItag;
  final int audioItag;
  final int videoSizeBytes;
  final Map<String, String> requestHeaders;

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
    this.isHls = false,
    required this.videoUrl,
    required this.audioUrl,
    required this.videoItag,
    required this.audioItag,
    this.videoSizeBytes = 0,
    this.requestHeaders = const {},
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
      isHls: map['isHls'] == true,
      videoUrl: (map['videoUrl'] as String?) ?? '',
      audioUrl: (map['audioUrl'] as String?) ?? '',
      videoItag: (map['videoItag'] as num?)?.toInt() ?? -1,
      audioItag: (map['audioItag'] as num?)?.toInt() ?? -1,
      videoSizeBytes: (map['videoSizeBytes'] as num?)?.toInt() ?? 0,
      requestHeaders: _parseHeadersMap(map['requestHeaders']),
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
  final Map<String, String> requestHeaders;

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
    this.requestHeaders = const {},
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
      requestHeaders: _parseHeadersMap(map['requestHeaders']),
    );
  }
}

/// Direct document, archive, APK, or generic downloadable web file.
class FileDownloadOption {
  final String title;
  final String fileName;
  final String url;
  final String extension;
  final String format;
  final String mimeType;
  final int estimatedBytes;
  final Map<String, String> requestHeaders;

  const FileDownloadOption({
    required this.title,
    required this.fileName,
    required this.url,
    required this.extension,
    required this.format,
    required this.mimeType,
    this.estimatedBytes = 0,
    this.requestHeaders = const {},
  });

  factory FileDownloadOption.fromMap(Map<dynamic, dynamic> map) {
    return FileDownloadOption(
      title: (map['title'] as String?) ?? 'Web File',
      fileName: (map['fileName'] as String?) ?? 'download.bin',
      url: (map['url'] as String?) ?? '',
      extension: (map['extension'] as String?) ?? 'bin',
      format: (map['format'] as String?) ?? 'FILE',
      mimeType: (map['mimeType'] as String?) ?? 'application/octet-stream',
      estimatedBytes: (map['estimatedBytes'] as num?)?.toInt() ?? 0,
      requestHeaders: _parseHeadersMap(map['requestHeaders']),
    );
  }
}

/// Individual slide (photo or video) from an Instagram/Facebook photo post or carousel.
class PostMediaItem {
  final int index;
  final String mediaKind; // "image" or "video"
  final String title;
  final String url;
  final String audioUrl;
  final bool needsMuxing;
  final String thumbnailUrl;
  final int width;
  final int height;
  final int resolution;
  final String format;
  final String qualityLabel;
  final int estimatedBytes;

  const PostMediaItem({
    required this.index,
    required this.mediaKind,
    required this.title,
    required this.url,
    this.audioUrl = '',
    this.needsMuxing = false,
    required this.thumbnailUrl,
    required this.width,
    required this.height,
    required this.resolution,
    required this.format,
    required this.qualityLabel,
    this.estimatedBytes = 0,
  });

  bool get isImage => mediaKind == 'image';
  bool get isVideo => mediaKind == 'video';

  factory PostMediaItem.fromMap(Map<dynamic, dynamic> map) {
    return PostMediaItem(
      index: (map['index'] as num?)?.toInt() ?? 0,
      mediaKind: (map['mediaKind'] as String?) ?? 'image',
      title: (map['title'] as String?) ?? 'Post Slide',
      url: (map['url'] as String?) ?? '',
      audioUrl: (map['audioUrl'] as String?) ?? '',
      needsMuxing: map['needsMuxing'] == true,
      thumbnailUrl: (map['thumbnailUrl'] as String?) ?? '',
      width: (map['width'] as num?)?.toInt() ?? 0,
      height: (map['height'] as num?)?.toInt() ?? 0,
      resolution: (map['resolution'] as num?)?.toInt() ?? 0,
      format: (map['format'] as String?) ?? 'JPG',
      qualityLabel: (map['qualityLabel'] as String?) ?? 'HD Photo',
      estimatedBytes: (map['estimatedBytes'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Full analyzed metadata and stream options for a single media entry.
class AnalyzedVideo {
  final String id;
  final String platform; // "youtube", "instagram", "facebook"
  final String mediaSubType; // "video", "reel", "photo", "carousel"
  final String title;
  final String url;
  final String uploader;
  final int durationSeconds;
  final String thumbnailUrl;
  final int viewCount;
  final List<VideoStreamOption> videoOptions;
  final List<AudioStreamOption> audioOptions;
  final List<AudioTrackOption> audioTracks;
  final List<PostMediaItem> postItems;
  final List<FileDownloadOption> fileOptions;

  const AnalyzedVideo({
    required this.id,
    this.platform = 'youtube',
    this.mediaSubType = 'video',
    required this.title,
    required this.url,
    required this.uploader,
    required this.durationSeconds,
    required this.thumbnailUrl,
    required this.viewCount,
    required this.videoOptions,
    required this.audioOptions,
    this.audioTracks = const [],
    this.postItems = const [],
    this.fileOptions = const [],
  });

  bool get isCarousel =>
      (mediaSubType == 'carousel' || postItems.length > 1) && postItems.isNotEmpty;

  bool get isPhotoOnly =>
      videoOptions.isEmpty &&
      audioOptions.isEmpty &&
      fileOptions.isEmpty &&
      postItems.length == 1 &&
      postItems.first.isImage;

  bool get isFileOnly =>
      videoOptions.isEmpty &&
      audioOptions.isEmpty &&
      postItems.isEmpty &&
      fileOptions.isNotEmpty;

  bool get isAudioOnly =>
      videoOptions.isEmpty &&
      postItems.isEmpty &&
      fileOptions.isEmpty &&
      audioOptions.isNotEmpty;

  bool get isNonYouTubePlatform => platform != 'youtube';
  bool get isSocialMedia => isNonYouTubePlatform;

  AudioTrackOption? get defaultAudioTrack {
    if (audioTracks.isEmpty) return null;
    for (final t in audioTracks) {
      if (t.isOriginal) return t;
    }
    return audioTracks.first;
  }

  factory AnalyzedVideo.fromMap(Map<dynamic, dynamic> map) {
    final rawVideos = (map['videoOptions'] as List?) ?? const [];
    final rawAudios = (map['audioOptions'] as List?) ?? const [];
    final rawTracks = (map['audioTracks'] as List?) ?? const [];
    final rawPostItems = (map['postItems'] as List?) ?? const [];
    final rawFileOptions = (map['fileOptions'] as List?) ?? const [];
    return AnalyzedVideo(
      id: (map['id'] as String?) ?? '',
      platform: (map['platform'] as String?) ?? 'youtube',
      mediaSubType: (map['mediaSubType'] as String?) ?? 'video',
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
      audioTracks: rawTracks
          .whereType<Map<dynamic, dynamic>>()
          .map(AudioTrackOption.fromMap)
          .toList(),
      postItems: rawPostItems
          .whereType<Map<dynamic, dynamic>>()
          .map(PostMediaItem.fromMap)
          .toList(),
      fileOptions: rawFileOptions
          .whereType<Map<dynamic, dynamic>>()
          .map(FileDownloadOption.fromMap)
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

/// Extracted YouTube playlist or channel feed with child video items for batch download.
class AnalyzedPlaylist {
  final String collectionType; // "playlist" or "channel"
  final String title;
  final String url;
  final String uploader;
  final String thumbnailUrl;
  final int streamCount;
  final List<MediaListEntry> items;
  final List<MediaListEntry> shortsItems;

  const AnalyzedPlaylist({
    this.collectionType = 'playlist',
    required this.title,
    required this.url,
    required this.uploader,
    required this.thumbnailUrl,
    required this.streamCount,
    required this.items,
    this.shortsItems = const [],
  });

  bool get isChannel => collectionType == 'channel';

  factory AnalyzedPlaylist.fromMap(Map<dynamic, dynamic> map) {
    final rawItems = (map['items'] as List?) ?? const [];
    final rawShorts = (map['shortsItems'] as List?) ?? const [];
    return AnalyzedPlaylist(
      collectionType: (map['collectionType'] as String?) ?? 'playlist',
      title: (map['title'] as String?) ?? 'Playlist',
      url: (map['url'] as String?) ?? '',
      uploader: (map['uploader'] as String?) ?? 'Playlist',
      thumbnailUrl: (map['thumbnailUrl'] as String?) ?? '',
      streamCount: (map['streamCount'] as num?)?.toInt() ?? rawItems.length,
      items: rawItems
          .whereType<Map<dynamic, dynamic>>()
          .map(MediaListEntry.fromMap)
          .toList(),
      shortsItems: rawShorts
          .whereType<Map<dynamic, dynamic>>()
          .map(MediaListEntry.fromMap)
          .toList(),
    );
  }
}
