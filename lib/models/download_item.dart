/// Lifecycle status of a download job.
enum DownloadStatus {
  queued,
  downloading,
  merging,
  encoding,
  paused,
  completed,
  failed,
  cancelled;

  bool get isActive =>
      this == DownloadStatus.queued ||
      this == DownloadStatus.downloading ||
      this == DownloadStatus.merging ||
      this == DownloadStatus.encoding;

  static DownloadStatus fromString(String value) {
    return DownloadStatus.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DownloadStatus.failed,
    );
  }
}

/// Persistent download queue & history record.
class DownloadItem {
  final String id;
  final String title;
  final String uploader;
  final String pageUrl;
  final String thumbnailUrl;
  final String mediaKind; // "video", "audio", or "image"
  final String format; // "MP4", "WebM", "MP3", "M4A", "OPUS", "JPG", "PNG", "WEBP"
  final String qualityLabel;
  final int resolution;
  final int bitrateKbps;
  final String videoUrl;
  final String audioUrl;
  final bool needsMuxing;
  final bool needsTranscode;
  final int videoItag;
  final int audioItag;
  final DownloadStatus status;
  final double progress;
  final int downloadedBytes;
  final int totalBytes;
  final int speedBps;
  final String phaseText;
  final String savedUri;
  final String displayPath;
  final String mimeType;
  final String errorMessage;
  final int createdAtMs;
  final int updatedAtMs;
  final bool isPrivate;

  const DownloadItem({
    required this.id,
    required this.title,
    required this.uploader,
    required this.pageUrl,
    required this.thumbnailUrl,
    required this.mediaKind,
    required this.format,
    required this.qualityLabel,
    required this.resolution,
    required this.bitrateKbps,
    required this.videoUrl,
    required this.audioUrl,
    required this.needsMuxing,
    required this.needsTranscode,
    required this.videoItag,
    required this.audioItag,
    required this.status,
    required this.progress,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.speedBps,
    required this.phaseText,
    required this.savedUri,
    required this.displayPath,
    required this.mimeType,
    required this.errorMessage,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.isPrivate = false,
  });

  static const Set<String> _imageFormats = {
    'JPG',
    'JPEG',
    'PNG',
    'WEBP',
    'GIF',
    'HEIC',
  };

  bool get isVideo => mediaKind == 'video';
  bool get isAudio => mediaKind == 'audio';
  bool get isDocument => mediaKind == 'file';
  bool get isImage =>
      mediaKind == 'image' ||
      (!isDocument &&
          (mimeType.toLowerCase().startsWith('image/') ||
              _imageFormats.contains(format.toUpperCase())));

  bool get isPlayableVideo => isVideo && !isImage && !isDocument;
  bool get isPlayableAudio => isAudio && !isImage && !isDocument;

  String get duplicateSignature =>
      '${pageUrl.trim()}|$mediaKind|$qualityLabel|${format.toUpperCase()}|${isPrivate ? 'priv' : 'pub'}';

  DownloadItem copyWith({
    DownloadStatus? status,
    double? progress,
    int? downloadedBytes,
    int? totalBytes,
    int? speedBps,
    String? phaseText,
    String? savedUri,
    String? displayPath,
    String? mimeType,
    String? errorMessage,
    int? updatedAtMs,
    bool? isPrivate,
  }) {
    return DownloadItem(
      id: id,
      title: title,
      uploader: uploader,
      pageUrl: pageUrl,
      thumbnailUrl: thumbnailUrl,
      mediaKind: mediaKind,
      format: format,
      qualityLabel: qualityLabel,
      resolution: resolution,
      bitrateKbps: bitrateKbps,
      videoUrl: videoUrl,
      audioUrl: audioUrl,
      needsMuxing: needsMuxing,
      needsTranscode: needsTranscode,
      videoItag: videoItag,
      audioItag: audioItag,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      speedBps: speedBps ?? this.speedBps,
      phaseText: phaseText ?? this.phaseText,
      savedUri: savedUri ?? this.savedUri,
      displayPath: displayPath ?? this.displayPath,
      mimeType: mimeType ?? this.mimeType,
      errorMessage: errorMessage ?? this.errorMessage,
      createdAtMs: createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      isPrivate: isPrivate ?? this.isPrivate,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'title': title,
      'uploader': uploader,
      'page_url': pageUrl,
      'thumbnail_url': thumbnailUrl,
      'media_kind': mediaKind,
      'format': format,
      'quality_label': qualityLabel,
      'resolution': resolution,
      'bitrate_kbps': bitrateKbps,
      'video_url': videoUrl,
      'audio_url': audioUrl,
      'needs_muxing': needsMuxing ? 1 : 0,
      'needs_transcode': needsTranscode ? 1 : 0,
      'video_itag': videoItag,
      'audio_itag': audioItag,
      'status': status.name,
      'progress': progress,
      'downloaded_bytes': downloadedBytes,
      'total_bytes': totalBytes,
      'phase_text': phaseText,
      'saved_uri': savedUri,
      'display_path': displayPath,
      'mime_type': mimeType,
      'error_message': errorMessage,
      'created_at_ms': createdAtMs,
      'updated_at_ms': updatedAtMs,
      'is_private': isPrivate ? 1 : 0,
    };
  }

  factory DownloadItem.fromDbMap(Map<String, dynamic> map) {
    return DownloadItem(
      id: map['id'] as String,
      title: map['title'] as String,
      uploader: map['uploader'] as String,
      pageUrl: map['page_url'] as String,
      thumbnailUrl: map['thumbnail_url'] as String,
      mediaKind: map['media_kind'] as String,
      format: map['format'] as String,
      qualityLabel: map['quality_label'] as String,
      resolution: (map['resolution'] as num).toInt(),
      bitrateKbps: (map['bitrate_kbps'] as num).toInt(),
      videoUrl: map['video_url'] as String,
      audioUrl: map['audio_url'] as String,
      needsMuxing: ((map['needs_muxing'] as num).toInt()) == 1,
      needsTranscode: ((map['needs_transcode'] as num).toInt()) == 1,
      videoItag: (map['video_itag'] as num).toInt(),
      audioItag: (map['audio_itag'] as num).toInt(),
      status: DownloadStatus.fromString(map['status'] as String),
      progress: (map['progress'] as num).toDouble(),
      downloadedBytes: (map['downloaded_bytes'] as num).toInt(),
      totalBytes: (map['total_bytes'] as num).toInt(),
      speedBps: 0,
      phaseText: map['phase_text'] as String,
      savedUri: map['saved_uri'] as String,
      displayPath: map['display_path'] as String,
      mimeType: map['mime_type'] as String,
      errorMessage: map['error_message'] as String,
      createdAtMs: (map['created_at_ms'] as num).toInt(),
      updatedAtMs: (map['updated_at_ms'] as num).toInt(),
      isPrivate: ((map['is_private'] as num?)?.toInt() ?? 0) == 1,
    );
  }
}
