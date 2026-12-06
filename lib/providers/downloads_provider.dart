import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/download_item.dart';
import '../models/media_analysis.dart';
import '../services/database_service.dart';
import '../services/native_bridge.dart';
import 'settings_provider.dart';

/// Manages persistent download queue, live foreground service events, and file operations.
class DownloadsNotifier extends Notifier<List<DownloadItem>> {
  static const _uuid = Uuid();
  StreamSubscription<Map<dynamic, dynamic>>? _sub;
  final Map<String, int> _lastDbWriteMs = {};
  final Map<String, String> _audioTrackKeys = {};
  final Map<String, Map<String, String>> _requestHeadersByTask = {};

  @override
  List<DownloadItem> build() {
    ref.onDispose(() {
      _sub?.cancel();
    });
    _init();
    return const [];
  }

  Future<void> _init() async {
    await reloadFromDb(normalizeInterrupted: true);
    unawaited(pruneMissingPublicDownloads());
    _sub = NativeBridge.instance.downloadEvents().listen(_handleNativeEvent);
  }

  Future<void> reloadFromDb({bool normalizeInterrupted = false}) async {
    try {
      final stored = await DatabaseService.instance.getAllDownloads();
      if (!normalizeInterrupted) {
        // Keep live speed/progress for active items already tracked in memory
        final activeById = {
          for (final d in state.where((e) => e.status.isActive)) d.id: d,
        };
        state = stored.map((row) => activeById[row.id] ?? row).toList();
        return;
      }

      final normalized = <DownloadItem>[];
      for (final item in stored) {
        if (item.status.isActive) {
          final paused = item.copyWith(
            status: DownloadStatus.paused,
            phaseText: 'Paused (tap Resume)',
            speedBps: 0,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          );
          normalized.add(paused);
          await DatabaseService.instance.upsertDownload(paused);
        } else {
          normalized.add(item);
        }
      }
      state = normalized;
    } catch (_) {
      // Ignore in widget test environments
    }
  }

  void _handleNativeEvent(Map<dynamic, dynamic> event) {
    final action = event['action'] as String?;
    final id = event['id'] as String?;
    if (id == null) return;

    if (action == 'external_enqueue') {
      if (state.any((e) => e.id == id)) return;
      final now = (event['createdAtMs'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;
      final newItem = DownloadItem(
        id: id,
        title: (event['title'] as String?) ?? 'YT Flow Media',
        uploader: (event['uploader'] as String?) ?? 'Unknown',
        pageUrl: (event['pageUrl'] as String?) ?? '',
        thumbnailUrl: (event['thumbnailUrl'] as String?) ?? '',
        mediaKind: (event['mediaKind'] as String?) ?? 'video',
        format: (event['format'] as String?) ?? 'MP4',
        qualityLabel: (event['qualityLabel'] as String?) ?? '720p',
        resolution: (event['resolution'] as num?)?.toInt() ?? 0,
        bitrateKbps: (event['bitrateKbps'] as num?)?.toInt() ?? 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: (event['needsMuxing'] as bool?) ?? false,
        needsTranscode: (event['needsTranscode'] as bool?) ?? false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.queued,
        progress: 0.0,
        downloadedBytes: 0,
        totalBytes: (event['totalBytes'] as num?)?.toInt() ?? 0,
        speedBps: 0,
        phaseText: 'Queued from Share...',
        savedUri: '',
        displayPath: '',
        mimeType: (event['mimeType'] as String?) ?? 'video/mp4',
        errorMessage: '',
        createdAtMs: now,
        updatedAtMs: now,
        isPrivate: event['isPrivate'] == true,
      );
      state = [newItem, ...state];
      return;
    }

    final idx = state.indexWhere((e) => e.id == id);
    if (idx < 0) return;

    final current = state[idx];
    final status =
        DownloadStatus.fromString((event['status'] as String?) ?? current.status.name);

    if (status == DownloadStatus.cancelled) {
      state = state.where((e) => e.id != id).toList();
      DatabaseService.instance.deleteById(id);
      _lastDbWriteMs.remove(id);
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final progress = (event['progress'] as num?)?.toDouble() ?? current.progress;
    final downloadedBytes =
        (event['downloadedBytes'] as num?)?.toInt() ?? current.downloadedBytes;
    final totalBytes = (event['totalBytes'] as num?)?.toInt() ?? current.totalBytes;
    final speedBps = (event['speedBps'] as num?)?.toInt() ?? 0;
    final phaseText = (event['phaseText'] as String?) ?? current.phaseText;
    final savedUri = (event['savedUri'] as String?) ?? current.savedUri;
    final displayPath = (event['displayPath'] as String?) ?? current.displayPath;
    final mimeType = (event['mimeType'] as String?) ?? current.mimeType;

    final updated = current.copyWith(
      status: status,
      progress: status == DownloadStatus.completed ? 1.0 : progress,
      downloadedBytes: downloadedBytes,
      totalBytes: totalBytes,
      speedBps: speedBps,
      phaseText: phaseText,
      savedUri: savedUri,
      displayPath: displayPath,
      mimeType: mimeType,
      errorMessage: status == DownloadStatus.failed ? phaseText : '',
      updatedAtMs: now,
    );

    final nextList = [...state];
    nextList[idx] = updated;
    state = nextList;

    final lastPersist = _lastDbWriteMs[id] ?? 0;
    final statusChanged = current.status != status;
    if (statusChanged || !status.isActive || (now - lastPersist) >= 1800) {
      _lastDbWriteMs[id] = now;
      DatabaseService.instance.upsertDownload(updated);
    }
  }

  /// Checks whether the exact same URL + mediaKind + quality + format already exists in the matching visibility scope.
  DownloadItem? findDuplicate({
    required String pageUrl,
    required String mediaKind,
    required String qualityLabel,
    required String format,
    bool isPrivate = false,
  }) {
    final sig =
        '${pageUrl.trim()}|$mediaKind|$qualityLabel|${format.toUpperCase()}|${isPrivate ? 'priv' : 'pub'}';
    for (final item in state) {
      if (item.duplicateSignature == sig &&
          (item.status.isActive ||
              item.status == DownloadStatus.paused ||
              item.status == DownloadStatus.completed)) {
        return item;
      }
    }
    return null;
  }

  Future<DownloadItem> enqueueVideo(
    AnalyzedVideo video,
    VideoStreamOption option, {
    AudioTrackOption? audioTrack,
    bool isPrivate = false,
  }) async {
    await NativeBridge.instance.requestPermissions();
    final now = DateTime.now().millisecondsSinceEpoch;
    final hasCustomTrack = audioTrack != null && video.audioTracks.length > 1;
    final trackTag =
        (hasCustomTrack && !audioTrack.isOriginal) ? ' • ${audioTrack.label}' : '';

    var chosenAudioUrl = option.audioUrl;
    var chosenAudioItag = option.audioItag;
    var totalBytes = option.estimatedBytes;

    if (hasCustomTrack && option.needsMuxing) {
      final tUrl = audioTrack.audioUrlForContainer(option.format);
      if (tUrl.isNotEmpty) {
        chosenAudioUrl = tUrl;
        final tItag = audioTrack.audioItagForContainer(option.format);
        if (tItag > 0) chosenAudioItag = tItag;
        final aBytes = audioTrack.bytesForVideoContainer(option.format);
        if (option.videoSizeBytes > 0 && aBytes > 0) {
          totalBytes = option.videoSizeBytes + aBytes;
        }
      }
    }

    final id = _uuid.v4();
    if (hasCustomTrack) {
      _audioTrackKeys[id] = audioTrack.trackKey;
    }
    if (option.requestHeaders.isNotEmpty) {
      _requestHeadersByTask[id] = option.requestHeaders;
    }

    final item = DownloadItem(
      id: id,
      title: video.title,
      uploader: video.uploader,
      pageUrl: video.url,
      thumbnailUrl: video.thumbnailUrl,
      mediaKind: 'video',
      format: option.format,
      qualityLabel: '${option.qualityLabel}$trackTag',
      resolution: option.resolution,
      bitrateKbps: 0,
      videoUrl: option.videoUrl,
      audioUrl: chosenAudioUrl,
      needsMuxing: option.needsMuxing,
      needsTranscode: false,
      videoItag: option.isHls ? -2 : option.videoItag,
      audioItag: chosenAudioItag,
      status: DownloadStatus.queued,
      progress: 0.0,
      downloadedBytes: 0,
      totalBytes: totalBytes,
      speedBps: 0,
      phaseText: isPrivate ? 'Queued (Private)...' : 'Queued...',
      savedUri: '',
      displayPath: '',
      mimeType: option.format.toUpperCase() == 'WEBM' ? 'video/webm' : 'video/mp4',
      errorMessage: '',
      createdAtMs: now,
      updatedAtMs: now,
      isPrivate: isPrivate,
    );

    await _persistAndDispatch(item, isResume: false);
    return item;
  }

  Future<DownloadItem> enqueueAudio(
    AnalyzedVideo video,
    AudioStreamOption option, {
    AudioTrackOption? audioTrack,
    bool isPrivate = false,
  }) async {
    await NativeBridge.instance.requestPermissions();
    final now = DateTime.now().millisecondsSinceEpoch;
    final hasCustomTrack = audioTrack != null && video.audioTracks.length > 1;
    final trackTag =
        (hasCustomTrack && !audioTrack.isOriginal) ? ' • ${audioTrack.label}' : '';

    var chosenAudioUrl = option.audioUrl;
    var chosenAudioItag = option.audioItag;
    if (hasCustomTrack) {
      final isMp3 = option.format.toUpperCase() == 'MP3';
      final tUrl = isMp3
          ? audioTrack.bestAudioUrl
          : audioTrack.audioUrlForContainer(option.format);
      if (tUrl.isNotEmpty) {
        chosenAudioUrl = tUrl;
        final tItag = isMp3
            ? audioTrack.bestAudioItag
            : audioTrack.audioItagForContainer(option.format);
        if (tItag > 0) chosenAudioItag = tItag;
      }
    }

    final id = _uuid.v4();
    if (hasCustomTrack) {
      _audioTrackKeys[id] = audioTrack.trackKey;
    }
    if (option.requestHeaders.isNotEmpty) {
      _requestHeadersByTask[id] = option.requestHeaders;
    }

    final mime = switch (option.format.toUpperCase()) {
      'MP3' => 'audio/mpeg',
      'M4A' => 'audio/mp4',
      _ => 'audio/webm',
    };
    final item = DownloadItem(
      id: id,
      title: video.title,
      uploader: video.uploader,
      pageUrl: video.url,
      thumbnailUrl: video.thumbnailUrl,
      mediaKind: 'audio',
      format: option.format,
      qualityLabel: '${option.qualityLabel}$trackTag',
      resolution: 0,
      bitrateKbps: option.bitrateKbps,
      videoUrl: '',
      audioUrl: chosenAudioUrl,
      needsMuxing: false,
      needsTranscode: option.needsTranscode,
      videoItag: -1,
      audioItag: chosenAudioItag,
      status: DownloadStatus.queued,
      progress: 0.0,
      downloadedBytes: 0,
      totalBytes: option.estimatedBytes,
      speedBps: 0,
      phaseText: isPrivate ? 'Queued (Private)...' : 'Queued...',
      savedUri: '',
      displayPath: '',
      mimeType: mime,
      errorMessage: '',
      createdAtMs: now,
      updatedAtMs: now,
      isPrivate: isPrivate,
    );

    await _persistAndDispatch(item, isResume: false);
    return item;
  }

  /// Enqueues any direct document, archive, APK, or generic web file.
  Future<DownloadItem> enqueueFile(
    AnalyzedVideo post,
    FileDownloadOption fileOpt, {
    bool isPrivate = false,
  }) async {
    await NativeBridge.instance.requestPermissions();
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = _uuid.v4();
    if (fileOpt.requestHeaders.isNotEmpty) {
      _requestHeadersByTask[id] = fileOpt.requestHeaders;
    }

    final item = DownloadItem(
      id: id,
      title: fileOpt.title.isNotEmpty ? fileOpt.title : post.title,
      uploader: post.uploader,
      pageUrl: post.url,
      thumbnailUrl: post.thumbnailUrl,
      mediaKind: 'file',
      format: fileOpt.format.toUpperCase(),
      qualityLabel: '${fileOpt.format.toUpperCase()} File',
      resolution: 0,
      bitrateKbps: 0,
      videoUrl: fileOpt.url,
      audioUrl: '',
      needsMuxing: false,
      needsTranscode: false,
      videoItag: -1,
      audioItag: -1,
      status: DownloadStatus.queued,
      progress: 0.0,
      downloadedBytes: 0,
      totalBytes: fileOpt.estimatedBytes,
      speedBps: 0,
      phaseText: isPrivate ? 'Queued (Private)...' : 'Queued...',
      savedUri: '',
      displayPath: '',
      mimeType: fileOpt.mimeType,
      errorMessage: '',
      createdAtMs: now,
      updatedAtMs: now,
      isPrivate: isPrivate,
    );

    await _persistAndDispatch(item, isResume: false);
    return item;
  }

  /// Enqueues one or more Instagram/Facebook photo or carousel video slides cleanly.
  Future<int> enqueuePostBatch({
    required AnalyzedVideo post,
    required List<PostMediaItem> items,
    bool isPrivate = false,
  }) async {
    if (items.isEmpty) return 0;
    await NativeBridge.instance.requestPermissions();
    final total = post.postItems.length;
    var queued = 0;

    for (final slide in items) {
      final fmt = slide.format.toUpperCase();
      final slideTag = total > 1 ? ' • Slide ${slide.index + 1}' : '';
      final slideUrl = total > 1
          ? '${post.url}#slide=${slide.index + 1}'
          : post.url;

      if (findDuplicate(
            pageUrl: slideUrl,
            mediaKind: slide.mediaKind,
            qualityLabel: slide.qualityLabel,
            format: fmt,
            isPrivate: isPrivate,
          ) !=
          null) {
        continue;
      }

      final id = _uuid.v4();
      _audioTrackKeys[id] = 'social_slide:${slide.index}';
      final now = DateTime.now().millisecondsSinceEpoch + queued;
      final mime = switch (fmt) {
        'MP4' => 'video/mp4',
        'PNG' => 'image/png',
        'WEBP' => 'image/webp',
        _ => 'image/jpeg',
      };

      final item = DownloadItem(
        id: id,
        title: '${post.title}$slideTag',
        uploader: post.uploader,
        pageUrl: slideUrl.split('#').first,
        thumbnailUrl: slide.thumbnailUrl.isNotEmpty
            ? slide.thumbnailUrl
            : post.thumbnailUrl,
        mediaKind: slide.mediaKind,
        format: fmt,
        qualityLabel: slide.qualityLabel,
        resolution: slide.isVideo ? slide.resolution : 0,
        bitrateKbps: 0,
        videoUrl: slide.url,
        audioUrl: slide.audioUrl,
        needsMuxing: slide.isVideo && slide.needsMuxing,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.queued,
        progress: 0.0,
        downloadedBytes: 0,
        totalBytes: slide.estimatedBytes,
        speedBps: 0,
        phaseText: isPrivate
            ? 'Queued (Private)...'
            : (slide.isImage ? 'Queued photo...' : 'Queued...'),
        savedUri: '',
        displayPath: '',
        mimeType: mime,
        errorMessage: '',
        createdAtMs: now,
        updatedAtMs: now,
        isPrivate: isPrivate,
      );

      await _persistAndDispatch(item, isResume: false);
      queued++;
    }
    return queued;
  }

  Future<int> enqueuePlaylistBatch({
    required List<MediaListEntry> items,
    required String mediaKind,
    required int targetResolution,
    required String videoFormat,
    required String audioFormat,
    required int audioBitrateKbps,
    bool isPrivate = false,
  }) async {
    await NativeBridge.instance.requestPermissions();
    var queuedCount = 0;
    for (final entry in items) {
      final qualityLabel = mediaKind == 'video'
          ? (targetResolution >= 2160 ? '4K (2160p)' : '${targetResolution}p')
          : '$audioBitrateKbps kbps';
      final fmt = mediaKind == 'video' ? videoFormat : audioFormat;
      if (findDuplicate(
            pageUrl: entry.url,
            mediaKind: mediaKind,
            qualityLabel: qualityLabel,
            format: fmt,
            isPrivate: isPrivate,
          ) !=
          null) {
        continue;
      }

      final now = DateTime.now().millisecondsSinceEpoch + queuedCount;
      final item = DownloadItem(
        id: _uuid.v4(),
        title: entry.title,
        uploader: entry.uploader,
        pageUrl: entry.url,
        thumbnailUrl: entry.thumbnailUrl,
        mediaKind: mediaKind,
        format: fmt,
        qualityLabel: qualityLabel,
        resolution: mediaKind == 'video' ? targetResolution : 0,
        bitrateKbps: mediaKind == 'audio' ? audioBitrateKbps : 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: mediaKind == 'video',
        needsTranscode: mediaKind == 'audio' && fmt.toUpperCase() == 'MP3',
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.queued,
        progress: 0.0,
        downloadedBytes: 0,
        totalBytes: 0,
        speedBps: 0,
        phaseText: isPrivate ? 'Queued (Private)...' : 'Queued from playlist...',
        savedUri: '',
        displayPath: '',
        mimeType: mediaKind == 'video'
            ? (fmt.toUpperCase() == 'WEBM' ? 'video/webm' : 'video/mp4')
            : (fmt.toUpperCase() == 'MP3'
                ? 'audio/mpeg'
                : (fmt.toUpperCase() == 'M4A' ? 'audio/mp4' : 'audio/webm')),
        errorMessage: '',
        createdAtMs: now,
        updatedAtMs: now,
        isPrivate: isPrivate,
      );
      await _persistAndDispatch(item, isResume: false);
      queuedCount++;
    }
    return queuedCount;
  }

  Future<void> pauseDownload(String id) async {
    await NativeBridge.instance.pauseDownload(id);
  }

  Future<void> pauseAllActive() async {
    for (final item in state.where((e) => e.status.isActive)) {
      await NativeBridge.instance.pauseDownload(item.id);
    }
  }

  Future<void> resumeOrRetry(DownloadItem item) async {
    final refreshed = item.copyWith(
      status: DownloadStatus.queued,
      phaseText: 'Resuming...',
      errorMessage: '',
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _persistAndDispatch(refreshed, isResume: true);
  }

  Future<void> cancelDownload(String id) async {
    await NativeBridge.instance.cancelDownload(id);
    state = state.where((e) => e.id != id).toList();
    await DatabaseService.instance.deleteById(id);
  }

  Future<bool> openItem(DownloadItem item) async {
    if (item.savedUri.isEmpty) return false;
    return NativeBridge.instance.openFile(item.savedUri, item.mimeType);
  }

  Future<bool> shareItem(DownloadItem item) async {
    if (item.savedUri.isEmpty) return false;
    return NativeBridge.instance.shareFile(item.savedUri, item.mimeType, item.title);
  }

  Future<void> deleteItem(DownloadItem item, {required bool deleteFromDevice}) async {
    if (deleteFromDevice && item.savedUri.isNotEmpty) {
      await NativeBridge.instance.deleteFile(item.savedUri);
    }
    state = state.where((e) => e.id != item.id).toList();
    await DatabaseService.instance.deleteById(item.id);
  }

  Future<void> clearCompletedHistory() async {
    state = state
        .where((e) => e.isPrivate || e.status != DownloadStatus.completed)
        .toList();
    await DatabaseService.instance.clearCompletedHistory();
  }

  Future<void> clearFinishedHistory() async {
    state = state
        .where(
          (e) =>
              e.isPrivate ||
              e.status.isActive ||
              e.status == DownloadStatus.paused,
        )
        .toList();
    await DatabaseService.instance.clearFinishedHistory();
  }

  Future<void> deleteAllCompletedFiles() async {
    final completedPublic = state
        .where((e) => !e.isPrivate && e.status == DownloadStatus.completed)
        .toList();
    for (final item in completedPublic) {
      if (item.savedUri.isNotEmpty) {
        await NativeBridge.instance.deleteFile(item.savedUri);
      }
      await DatabaseService.instance.deleteById(item.id);
    }
    state = state
        .where((e) => e.isPrivate || e.status != DownloadStatus.completed)
        .toList();
  }

  @visibleForTesting
  Future<void> persistDownloadRecord(DownloadItem item) async {
    await DatabaseService.instance.upsertDownload(item);
  }

  @visibleForTesting
  Future<void> deleteDownloadRecord(String id) async {
    await DatabaseService.instance.deleteById(id);
  }

  Future<void> _updateTransferredItem(
    DownloadItem item, {
    required bool targetIsPrivate,
    required Map<dynamic, dynamic> transferResult,
  }) async {
    final savedUri = (transferResult['savedUri'] as String?) ?? '';
    final displayPath = (transferResult['displayPath'] as String?) ?? '';
    final fileSize =
        (transferResult['fileSize'] as num?)?.toInt() ?? item.totalBytes;
    if (savedUri.isEmpty) {
      throw StateError('Failed to update file storage location.');
    }
    final updated = item.copyWith(
      isPrivate: targetIsPrivate,
      savedUri: savedUri,
      displayPath: displayPath,
      totalBytes: fileSize > 0 ? fileSize : item.totalBytes,
      downloadedBytes: fileSize > 0 ? fileSize : item.downloadedBytes,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final nextList = [...state];
    final idx = nextList.indexWhere((e) => e.id == item.id);
    if (idx >= 0) {
      nextList[idx] = updated;
      state = nextList;
    }
    await persistDownloadRecord(updated);
  }

  Future<void> movePrivateItemToPublic(DownloadItem item) async {
    final settings = ref.read(settingsProvider);
    final res = await NativeBridge.instance.vaultMoveToPublic(
      uri: item.savedUri,
      title: item.title,
      format: item.format,
      mimeType: item.mimeType,
      mediaKind: item.mediaKind,
      locationMode: settings.downloadLocation.key,
      artist: item.uploader,
    );
    await _updateTransferredItem(item, targetIsPrivate: false, transferResult: res);
  }

  Future<void> movePublicItemToPrivate(DownloadItem item) async {
    final res = await NativeBridge.instance.vaultMoveToPrivate(
      uri: item.savedUri,
      format: item.format,
      mediaKind: item.mediaKind,
    );
    await _updateTransferredItem(item, targetIsPrivate: true, transferResult: res);
  }

  Future<List<String>> importExternalFilesToPrivate(
    List<Map<dynamic, dynamic>> importedRaw,
  ) async {
    if (importedRaw.isEmpty) return const [];
    final nowBase = DateTime.now().millisecondsSinceEpoch;
    final added = <DownloadItem>[];
    final sourceUris = <String>[];

    for (var i = 0; i < importedRaw.length; i++) {
      final raw = importedRaw[i];
      final savedUri = (raw['savedUri'] as String?) ?? '';
      if (savedUri.isEmpty) continue;
      final totalBytes = (raw['totalBytes'] as num?)?.toInt() ?? 0;
      final sourceUri = (raw['sourceUri'] as String?) ?? '';
      if (sourceUri.isNotEmpty) sourceUris.add(sourceUri);

      final item = DownloadItem(
        id: _uuid.v4(),
        title: (raw['title'] as String?) ?? 'Private Media',
        uploader: (raw['uploader'] as String?) ?? 'Phone Storage',
        pageUrl: sourceUri,
        thumbnailUrl: '',
        mediaKind: (raw['mediaKind'] as String?) ?? 'video',
        format: (raw['format'] as String?) ?? 'MP4',
        qualityLabel: (raw['qualityLabel'] as String?) ?? 'Imported',
        resolution: 0,
        bitrateKbps: 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: totalBytes,
        totalBytes: totalBytes,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: savedUri,
        displayPath: 'Private Folder',
        mimeType: (raw['mimeType'] as String?) ?? 'video/mp4',
        errorMessage: '',
        createdAtMs: nowBase + i,
        updatedAtMs: nowBase + i,
        isPrivate: true,
      );
      await persistDownloadRecord(item);
      added.add(item);
    }

    if (added.isNotEmpty) {
      state = [...added.reversed, ...state];
    }
    return sourceUris;
  }

  /// Syncs public completed downloads against actual device storage (Gallery / File Manager)
  /// and automatically removes entries whose underlying files were deleted outside YT Flow.
  Future<List<String>> pruneMissingPublicDownloads() async {
    final candidates = state
        .where(
          (e) =>
              !e.isPrivate &&
              e.status == DownloadStatus.completed &&
              e.savedUri.isNotEmpty,
        )
        .map((e) => {'id': e.id, 'uri': e.savedUri})
        .toList();
    if (candidates.isEmpty) return const [];

    try {
      final missingIds = await NativeBridge.instance.findMissingFiles(candidates);
      if (missingIds.isEmpty) return const [];
      final missingSet = missingIds.toSet();
      state = state.where((e) => !missingSet.contains(e.id)).toList();
      for (final id in missingSet) {
        await deleteDownloadRecord(id);
      }
      return missingSet.toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> removePrivateCompletedFromState() async {
    state = state
        .where((e) => !(e.isPrivate && e.status == DownloadStatus.completed))
        .toList();
    await DatabaseService.instance.deletePrivateCompletedHistory();
  }

  Future<void> _persistAndDispatch(DownloadItem item, {required bool isResume}) async {
    final idx = state.indexWhere((e) => e.id == item.id);
    if (idx >= 0) {
      final copy = [...state];
      copy[idx] = item;
      state = copy;
    } else {
      state = [item, ...state];
    }
    await persistDownloadRecord(item);

    final settings = ref.read(settingsProvider);
    final reqHeaders = _requestHeadersByTask[item.id];
    final payload = <String, dynamic>{
      'id': item.id,
      'title': item.title,
      'uploader': item.uploader,
      'pageUrl': item.pageUrl,
      'thumbnailUrl': item.thumbnailUrl,
      'mediaKind': item.mediaKind,
      'format': item.format,
      'qualityLabel': item.qualityLabel,
      'resolution': item.resolution,
      'bitrateKbps': item.bitrateKbps,
      'videoUrl': item.videoUrl,
      'audioUrl': item.audioUrl,
      'needsMuxing': item.needsMuxing,
      'needsTranscode': item.needsTranscode,
      'videoItag': item.videoItag,
      'audioItag': item.audioItag,
      'expectedBytes': item.totalBytes,
      'locationMode':
          item.isPrivate ? 'private_vault' : settings.downloadLocation.key,
      'wifiOnly': settings.wifiOnly,
      'notificationsEnabled': settings.notificationsEnabled,
      'audioTrackKey': _audioTrackKeys[item.id] ?? '',
      'isPrivate': item.isPrivate,
      'requestHeadersJson':
          (reqHeaders != null && reqHeaders.isNotEmpty) ? jsonEncode(reqHeaders) : '',
    };

    if (isResume) {
      await NativeBridge.instance.resumeDownload(payload);
    } else {
      await NativeBridge.instance.enqueueDownload(payload);
    }
  }
}

final downloadsProvider = NotifierProvider<DownloadsNotifier, List<DownloadItem>>(
  DownloadsNotifier.new,
);
