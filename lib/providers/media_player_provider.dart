import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/formatters.dart';
import '../models/download_item.dart';
import '../models/media_analysis.dart';
import '../services/native_bridge.dart';

enum PlayerDisplayMode { closed, mini, expanded, fullscreen }

enum AudioRepeatMode { off, all, one }

/// Unified state for YT Flow's Landscape Video Player and Minimal Background Music Player.
class MediaPlayerState {
  final DownloadItem? currentItem;
  final List<DownloadItem> queue;
  final PlayerDisplayMode displayMode;
  final int? textureId;
  final int videoWidth;
  final int videoHeight;
  final bool isLoading;
  final bool isPlaying;
  final bool isCompleted;
  final int positionMs;
  final int durationMs;
  final double speed;
  final bool shuffle;
  final AudioRepeatMode repeatMode;
  final int? sleepRemainingSeconds;
  final bool sleepAfterTrack;
  final Uint8List? embeddedArtwork;
  final String? errorMessage;

  const MediaPlayerState({
    this.currentItem,
    this.queue = const [],
    this.displayMode = PlayerDisplayMode.closed,
    this.textureId,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.isLoading = false,
    this.isPlaying = false,
    this.isCompleted = false,
    this.positionMs = 0,
    this.durationMs = 0,
    this.speed = 1.0,
    this.shuffle = false,
    this.repeatMode = AudioRepeatMode.all,
    this.sleepRemainingSeconds,
    this.sleepAfterTrack = false,
    this.embeddedArtwork,
    this.errorMessage,
  });

  bool get isActive =>
      currentItem != null && displayMode != PlayerDisplayMode.closed;

  bool get hasSleepTimer =>
      sleepAfterTrack || (sleepRemainingSeconds ?? 0) > 0;

  int get currentIndex {
    final cur = currentItem;
    if (cur == null) return -1;
    return queue.indexWhere((e) => e.id == cur.id);
  }

  double get nativeAspectRatio {
    if (videoWidth > 0 && videoHeight > 0) {
      return videoWidth / videoHeight;
    }
    return isPortraitVideo ? (9 / 16) : (16 / 9);
  }

  bool get isPortraitVideo {
    if (videoWidth > 0 && videoHeight > 0) {
      return videoHeight >= videoWidth;
    }
    return MediaPlayerNotifier.isLikelyPortraitVideoUrl(
      currentItem?.pageUrl ?? '',
    );
  }

  MediaPlayerState copyWith({
    DownloadItem? currentItem,
    bool clearCurrentItem = false,
    List<DownloadItem>? queue,
    PlayerDisplayMode? displayMode,
    int? textureId,
    bool clearTextureId = false,
    int? videoWidth,
    int? videoHeight,
    bool? isLoading,
    bool? isPlaying,
    bool? isCompleted,
    int? positionMs,
    int? durationMs,
    double? speed,
    bool? shuffle,
    AudioRepeatMode? repeatMode,
    int? sleepRemainingSeconds,
    bool clearSleepSeconds = false,
    bool? sleepAfterTrack,
    Uint8List? embeddedArtwork,
    bool clearArtwork = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return MediaPlayerState(
      currentItem: clearCurrentItem ? null : (currentItem ?? this.currentItem),
      queue: queue ?? this.queue,
      displayMode: displayMode ?? this.displayMode,
      textureId: clearTextureId ? null : (textureId ?? this.textureId),
      videoWidth: videoWidth ?? this.videoWidth,
      videoHeight: videoHeight ?? this.videoHeight,
      isLoading: isLoading ?? this.isLoading,
      isPlaying: isPlaying ?? this.isPlaying,
      isCompleted: isCompleted ?? this.isCompleted,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      speed: speed ?? this.speed,
      shuffle: shuffle ?? this.shuffle,
      repeatMode: repeatMode ?? this.repeatMode,
      sleepRemainingSeconds: clearSleepSeconds
          ? null
          : (sleepRemainingSeconds ?? this.sleepRemainingSeconds),
      sleepAfterTrack: sleepAfterTrack ?? this.sleepAfterTrack,
      embeddedArtwork:
          clearArtwork ? null : (embeddedArtwork ?? this.embeddedArtwork),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class MediaPlayerNotifier extends Notifier<MediaPlayerState> {
  StreamSubscription<Map<dynamic, dynamic>>? _eventSub;
  Timer? _sleepTimer;
  bool _disposed = false;
  int _loadGeneration = 0;
  bool? _lastVideoPortraitOrientation;

  static bool isLikelyPortraitVideoUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('/shorts/') ||
        lower.contains('/reel/') ||
        lower.contains('/reels/');
  }

  @override
  MediaPlayerState build() {
    _disposed = false;
    _attachEventStream();
    ref.onDispose(() {
      _disposed = true;
      _sleepTimer?.cancel();
      _sleepTimer = null;
      _eventSub?.cancel();
      _eventSub = null;
    });
    return const MediaPlayerState();
  }

  void _attachEventStream() {
    try {
      _eventSub = NativeBridge.instance.playerEvents().listen(
        _handleNativeEvent,
        onError: (_) {
          // Ignore in unit tests without platform EventChannel
        },
      );
    } catch (_) {
      // Ignore in widget tests
    }
  }

  void _handleNativeEvent(Map<dynamic, dynamic> event) {
    if (_disposed) return;
    final type = (event['type'] as String?) ?? '';

    if (type == 'action') {
      final action = (event['action'] as String?) ?? '';
      switch (action) {
        case 'previous':
          unawaited(playPrevious());
        case 'next':
          unawaited(playNext());
        case 'close':
          unawaited(close());
        case 'expand':
          expand();
      }
      return;
    }

    if (!state.isActive) return;

    if (type == 'noisy_pause') {
      state = state.copyWith(isPlaying: false);
      return;
    }

    if (type == 'error') {
      state = state.copyWith(
        isLoading: false,
        isPlaying: false,
        errorMessage:
            (event['message'] as String?) ?? 'Unable to play this media file.',
      );
      return;
    }

    if (type == 'disposed') return;

    final rawTex = (event['textureId'] as num?)?.toInt();
    final pos = (event['positionMs'] as num?)?.toInt();
    final dur = (event['durationMs'] as num?)?.toInt();
    final vw = (event['videoWidth'] as num?)?.toInt();
    final vh = (event['videoHeight'] as num?)?.toInt();
    final spd = (event['speed'] as num?)?.toDouble();
    final playing = event['isPlaying'] == true;
    final completed = type == 'completed';

    state = state.copyWith(
      isLoading: type == 'prepared' ? false : state.isLoading,
      isPlaying: completed ? false : playing,
      isCompleted: completed,
      textureId: rawTex ?? state.textureId,
      positionMs: pos ?? state.positionMs,
      durationMs: (dur != null && dur > 0) ? dur : state.durationMs,
      videoWidth: (vw != null && vw > 0) ? vw : state.videoWidth,
      videoHeight: (vh != null && vh > 0) ? vh : state.videoHeight,
      speed: spd ?? state.speed,
      clearError: true,
    );

    if ((state.currentItem?.isPlayableVideo ?? false) &&
        vw != null &&
        vw > 0 &&
        vh != null &&
        vh > 0) {
      final actualPortrait = vh >= vw;
      if (_lastVideoPortraitOrientation != actualPortrait) {
        unawaited(_enterFullscreenVideoUi(portrait: actualPortrait));
      }
    }

    if (completed && (state.currentItem?.isAudio ?? false)) {
      _onAudioTrackCompleted();
    }
  }

  Future<void> _onAudioTrackCompleted() async {
    if (state.sleepAfterTrack) {
      await close();
      return;
    }
    if (state.repeatMode == AudioRepeatMode.one) {
      await seekTo(0);
      await play();
      return;
    }
    await playNext(fromAutoComplete: true);
  }

  /// Builds a strict same-category playback pool (Music-only for audio, Video-only for video).
  static List<DownloadItem> filterQueueFor(
    DownloadItem item,
    List<DownloadItem> allDownloads,
  ) {
    if (!item.isPlayableVideo && !item.isPlayableAudio) {
      return const [];
    }
    final pool = allDownloads
        .where(
          (e) =>
              e.status == DownloadStatus.completed &&
              e.savedUri.isNotEmpty &&
              e.isPrivate == item.isPrivate &&
              (item.isPlayableVideo ? e.isPlayableVideo : e.isPlayableAudio),
        )
        .toList();
    if (!pool.any((e) => e.id == item.id)) {
      pool.insert(0, item);
    }
    return pool;
  }

  Future<bool> openItem(
    DownloadItem item,
    List<DownloadItem> allDownloads, {
    bool openExpanded = true,
    int initialDurationMs = 0,
  }) async {
    if (item.savedUri.isEmpty ||
        (!item.isPlayableVideo && !item.isPlayableAudio)) {
      return false;
    }

    final isVideoItem = item.isPlayableVideo;
    final pool = filterQueueFor(item, allDownloads);

    final targetMode = isVideoItem
        ? PlayerDisplayMode.fullscreen
        : (openExpanded
            ? PlayerDisplayMode.expanded
            : (state.displayMode == PlayerDisplayMode.mini
                ? PlayerDisplayMode.mini
                : PlayerDisplayMode.expanded));

    if (isVideoItem) {
      // Disable audio sleep timers and start fullscreen in actual aspect orientation (9:16 portrait or 16:9 landscape).
      cancelSleepTimer();
      await _enterFullscreenVideoUi(
        portrait: isLikelyPortraitVideoUrl(item.pageUrl),
      );
    } else {
      _lastVideoPortraitOrientation = null;
      if (state.displayMode == PlayerDisplayMode.fullscreen) {
        await _restoreSystemUi();
      }
      unawaited(
        NativeBridge.instance.requestPermissions().catchError((_) => true),
      );
    }

    final gen = ++_loadGeneration;
    state = state.copyWith(
      currentItem: item,
      queue: pool,
      displayMode: targetMode,
      clearTextureId: true,
      clearArtwork: true,
      clearError: true,
      videoWidth: 0,
      videoHeight: 0,
      isLoading: true,
      isPlaying: false,
      isCompleted: false,
      positionMs: 0,
      durationMs: initialDurationMs,
    );

    try {
      final res = await NativeBridge.instance.loadMedia(
        uri: item.savedUri,
        isVideo: isVideoItem,
        speed: state.speed,
        title: item.title,
        artist: item.uploader,
        isPrivate: item.isPrivate,
      );
      if (_disposed || gen != _loadGeneration) return true;
      final texId = (res['textureId'] as num?)?.toInt();
      if (texId != null) {
        state = state.copyWith(textureId: texId);
      }
    } catch (e) {
      if (_disposed || gen != _loadGeneration) return false;
      final msg = Formatters.extractErrorMessage(e, 'Could not play media file.');
      state = state.copyWith(
        isLoading: false,
        isPlaying: false,
        errorMessage: msg,
      );
      return false;
    }

    if (!isVideoItem && !item.savedUri.startsWith('http')) {
      unawaited(_loadAudioArtwork(item.savedUri, gen));
    }
    return true;
  }

  /// Resolves the best directly playable progressive HTTPS stream URL for
  /// watching or listening before downloading.
  static String resolveOnlinePlayableUrl(
    AnalyzedVideo video, {
    bool audioOnly = false,
    VideoStreamOption? preferredVideo,
    AudioStreamOption? preferredAudio,
    AudioTrackOption? audioTrack,
  }) {
    if (audioOnly) {
      if (audioTrack != null && audioTrack.isOriginal) {
        final trackUrl = audioTrack.audioUrlForContainer(
          preferredAudio?.format ?? 'M4A',
        );
        if (trackUrl.startsWith('https://')) return trackUrl;
      }
      if (preferredAudio != null &&
          preferredAudio.audioUrl.startsWith('https://')) {
        return preferredAudio.audioUrl;
      }
      for (final a in video.audioOptions) {
        if (a.audioUrl.startsWith('https://')) return a.audioUrl;
      }
      return '';
    }

    if (preferredVideo != null &&
        !preferredVideo.needsMuxing &&
        preferredVideo.videoUrl.startsWith('https://')) {
      return preferredVideo.videoUrl;
    }
    if (video.streamUrl.startsWith('https://')) {
      return video.streamUrl;
    }
    for (final v in video.videoOptions) {
      if (!v.needsMuxing &&
          v.format.toUpperCase() == 'MP4' &&
          v.videoUrl.startsWith('https://')) {
        return v.videoUrl;
      }
    }
    for (final v in video.videoOptions) {
      if (!v.needsMuxing && v.videoUrl.startsWith('https://')) {
        return v.videoUrl;
      }
    }
    if (preferredVideo != null &&
        preferredVideo.videoUrl.startsWith('https://')) {
      return preferredVideo.videoUrl;
    }
    for (final v in video.videoOptions) {
      if (v.videoUrl.startsWith('https://')) return v.videoUrl;
    }
    return '';
  }

  /// Streams an extracted [AnalyzedVideo] online directly in YT Flow's built-in
  /// player without saving or polluting local downloads.
  Future<bool> openOnlineStream(
    AnalyzedVideo video, {
    bool audioOnly = false,
    VideoStreamOption? preferredVideo,
    AudioStreamOption? preferredAudio,
    AudioTrackOption? audioTrack,
  }) async {
    final streamUrl = resolveOnlinePlayableUrl(
      video,
      audioOnly: audioOnly,
      preferredVideo: preferredVideo,
      preferredAudio: preferredAudio,
      audioTrack: audioTrack,
    );
    if (streamUrl.isEmpty) return false;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final item = DownloadItem(
      id: 'stream_${video.id}_$nowMs',
      title: video.title,
      uploader: video.uploader,
      pageUrl: video.url,
      thumbnailUrl: video.thumbnailUrl,
      mediaKind: audioOnly ? 'audio' : 'video',
      format: audioOnly
          ? (preferredAudio?.format ?? 'M4A')
          : (preferredVideo?.format ?? 'MP4'),
      qualityLabel: audioOnly
          ? (preferredAudio?.qualityLabel ?? 'Stream')
          : 'Online Stream',
      resolution: audioOnly ? 0 : (preferredVideo?.resolution ?? 720),
      bitrateKbps: audioOnly ? (preferredAudio?.bitrateKbps ?? 128) : 0,
      videoUrl: audioOnly ? '' : streamUrl,
      audioUrl: audioOnly ? streamUrl : '',
      needsMuxing: false,
      needsTranscode: false,
      videoItag: -1,
      audioItag: -1,
      status: DownloadStatus.completed,
      progress: 1.0,
      downloadedBytes: 0,
      totalBytes: 0,
      speedBps: 0,
      phaseText: 'Streaming',
      savedUri: streamUrl,
      displayPath: 'Online Stream',
      mimeType: audioOnly ? 'audio/mp4' : 'video/mp4',
      errorMessage: '',
      createdAtMs: nowMs,
      updatedAtMs: nowMs,
      isPrivate: false,
    );
    return openItem(
      item,
      [item],
      initialDurationMs: video.durationSeconds > 0
          ? video.durationSeconds * 1000
          : 0,
    );
  }

  Future<void> retryCurrent() async {
    final cur = state.currentItem;
    if (cur == null) return;
    await openItem(
      cur,
      state.queue.isNotEmpty ? state.queue : [cur],
      openExpanded: state.displayMode != PlayerDisplayMode.mini,
      initialDurationMs: state.durationMs,
    );
  }

  Future<void> _loadAudioArtwork(String uri, int gen) async {
    try {
      final bytes = await NativeBridge.instance.getMediaArtwork(uri);
      if (_disposed || gen != _loadGeneration) return;
      if (bytes != null && bytes.isNotEmpty) {
        state = state.copyWith(embeddedArtwork: bytes);
      }
    } catch (_) {
      // Fall back cleanly to thumbnailUrl / monochrome icon
    }
  }

  Future<void> play() async {
    if (!state.isActive) return;
    if (state.isCompleted) {
      await seekTo(0);
    }
    state = state.copyWith(isPlaying: true, isCompleted: false);
    try {
      await NativeBridge.instance.playMedia();
    } catch (_) {}
  }

  Future<void> pause() async {
    if (!state.isActive) return;
    state = state.copyWith(isPlaying: false);
    try {
      await NativeBridge.instance.pauseMedia();
    } catch (_) {}
  }

  Future<void> togglePlayPause() async {
    if (state.isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> seekTo(int positionMs) async {
    if (!state.isActive) return;
    final clamped = state.durationMs > 0
        ? positionMs.clamp(0, state.durationMs)
        : positionMs.clamp(0, 1 << 30);
    state = state.copyWith(positionMs: clamped, isCompleted: false);
    try {
      await NativeBridge.instance.seekMedia(clamped);
    } catch (_) {}
  }

  Future<void> seekRelative(int deltaMs) async {
    await seekTo(state.positionMs + deltaMs);
  }

  Future<void> setSpeed(double speed) async {
    final normalized = speed.clamp(0.5, 2.0);
    state = state.copyWith(speed: normalized);
    try {
      await NativeBridge.instance.setMediaSpeed(normalized);
    } catch (_) {}
  }

  void toggleShuffle() {
    state = state.copyWith(shuffle: !state.shuffle);
  }

  void cycleRepeatMode() {
    final next = switch (state.repeatMode) {
      AudioRepeatMode.off => AudioRepeatMode.all,
      AudioRepeatMode.all => AudioRepeatMode.one,
      AudioRepeatMode.one => AudioRepeatMode.off,
    };
    state = state.copyWith(repeatMode: next);
  }

  void setSleepTimerMinutes(int? minutes) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (minutes == null || minutes <= 0) {
      state = state.copyWith(clearSleepSeconds: true, sleepAfterTrack: false);
      return;
    }
    state = state.copyWith(
      sleepRemainingSeconds: minutes * 60,
      sleepAfterTrack: false,
    );
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_disposed || !state.isActive || (state.currentItem?.isVideo ?? true)) {
        timer.cancel();
        return;
      }
      final rem = (state.sleepRemainingSeconds ?? 0) - 1;
      if (rem <= 0) {
        timer.cancel();
        _sleepTimer = null;
        unawaited(close());
      } else {
        state = state.copyWith(sleepRemainingSeconds: rem);
      }
    });
  }

  void setSleepAfterTrack(bool enabled) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    state = state.copyWith(
      clearSleepSeconds: true,
      sleepAfterTrack: enabled,
    );
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    state = state.copyWith(clearSleepSeconds: true, sleepAfterTrack: false);
  }

  Future<void> playNext({bool fromAutoComplete = false}) async {
    final q = state.queue;
    if (q.isEmpty) return;
    final idx = state.currentIndex;

    int nextIdx;
    if (state.shuffle && q.length > 1) {
      final rng = Random();
      do {
        nextIdx = rng.nextInt(q.length);
      } while (nextIdx == idx);
    } else if (idx >= 0 && idx + 1 < q.length) {
      nextIdx = idx + 1;
    } else if (!fromAutoComplete || state.repeatMode == AudioRepeatMode.all) {
      nextIdx = 0;
    } else {
      return;
    }

    await openItem(q[nextIdx], q, openExpanded: false);
  }

  Future<void> playPrevious() async {
    final q = state.queue;
    if (q.isEmpty) return;
    if (state.positionMs > 4000) {
      await seekTo(0);
      return;
    }
    final idx = state.currentIndex;
    final prevIdx = idx > 0 ? idx - 1 : q.length - 1;
    await openItem(q[prevIdx], q, openExpanded: false);
  }

  Future<void> minimize() async {
    if (!state.isActive) return;
    // Video has no mini player: closing exits directly back to the library.
    if (state.currentItem?.isVideo ?? false) {
      await close();
      return;
    }
    state = state.copyWith(displayMode: PlayerDisplayMode.mini);
  }

  void expand() {
    if (!state.isActive) return;
    if (state.currentItem?.isVideo ?? false) {
      state = state.copyWith(displayMode: PlayerDisplayMode.fullscreen);
    } else {
      state = state.copyWith(displayMode: PlayerDisplayMode.expanded);
    }
  }

  Future<void> close() async {
    _loadGeneration++;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _lastVideoPortraitOrientation = null;
    final wasVideo = state.currentItem?.isVideo ?? false;
    final wasFullscreen = state.displayMode == PlayerDisplayMode.fullscreen;
    state = const MediaPlayerState();
    if (wasVideo || wasFullscreen) {
      await _restoreSystemUi();
    }
    try {
      await NativeBridge.instance.disposeMedia();
    } catch (_) {}
  }

  Future<void> _enterFullscreenVideoUi({required bool portrait}) async {
    _lastVideoPortraitOrientation = portrait;
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(
        portrait
            ? const [DeviceOrientation.portraitUp]
            : const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ],
      );
    } catch (_) {}
  }

  Future<void> _restoreSystemUi() async {
    try {
      await NativeBridge.instance.setWindowBrightness(-1.0);
    } catch (_) {}
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    } catch (_) {}
  }
}

final mediaPlayerProvider =
    NotifierProvider<MediaPlayerNotifier, MediaPlayerState>(
  MediaPlayerNotifier.new,
);
