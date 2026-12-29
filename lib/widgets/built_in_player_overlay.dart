import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../models/download_item.dart';
import '../providers/downloads_provider.dart';
import '../providers/media_player_provider.dart';
import '../services/native_bridge.dart';
import 'cached_media_thumb.dart';

enum _VideoGestureKind { none, brightness, volume, seek, speedHold }

/// Renders the Audio Mini Bar, Minimal Music Player, or Landscape Fit-to-Width Gesture Video Player.
class BuiltInPlayerOverlay extends ConsumerStatefulWidget {
  const BuiltInPlayerOverlay({super.key});

  @override
  ConsumerState<BuiltInPlayerOverlay> createState() =>
      _BuiltInPlayerOverlayState();
}

class _BuiltInPlayerOverlayState extends ConsumerState<BuiltInPlayerOverlay> {
  static const List<double> _speedSteps = [0.75, 1.0, 1.25, 1.5, 2.0];

  bool _hudVisible = true;
  bool _controlsLocked = false;
  double? _scrubValueMs;
  Timer? _hudHideTimer;
  Timer? _gestureHudTimer;

  // Landscape gesture states
  _VideoGestureKind _activeGesture = _VideoGestureKind.none;
  bool _verticalDragIsRight = false;
  double _brightnessLevel = 0.5;
  double? _volumeLevel;
  double _preHoldSpeed = 1.0;
  int _seekOriginMs = 0;
  int _seekTargetMs = 0;
  double _horizontalDragAccumPx = 0.0;
  String? _quickFeedbackLabel;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ps = ref.read(mediaPlayerProvider);
      if (ps.isActive &&
          (ps.currentItem?.isPlayableVideo ?? false) &&
          ps.isPlaying) {
        _resetHudTimer(ps);
      }
    });
  }

  @override
  void dispose() {
    _hudHideTimer?.cancel();
    _gestureHudTimer?.cancel();
    super.dispose();
  }

  void _resetHudTimer(MediaPlayerState ps) {
    _hudHideTimer?.cancel();
    if (ps.displayMode == PlayerDisplayMode.fullscreen &&
        ps.isPlaying &&
        !_controlsLocked) {
      _hudHideTimer = Timer(const Duration(milliseconds: 2500), () {
        if (mounted) {
          setState(() => _hudVisible = false);
        }
      });
    }
  }

  void _hideHudNow() {
    _hudHideTimer?.cancel();
    if (_hudVisible) {
      setState(() => _hudVisible = false);
    }
  }

  void _flashGestureHud(String label) {
    _gestureHudTimer?.cancel();
    setState(() => _quickFeedbackLabel = label);
    _gestureHudTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted && _activeGesture == _VideoGestureKind.none) {
        setState(() => _quickFeedbackLabel = null);
      }
    });
  }

  void _cycleSpeed(MediaPlayerState ps) {
    final notifier = ref.read(mediaPlayerProvider.notifier);
    final idx = _speedSteps.indexWhere((s) => (s - ps.speed).abs() < 0.05);
    final next = _speedSteps[(idx + 1) % _speedSteps.length];
    notifier.setSpeed(next);
  }

  String _msLabel(int ms) {
    final safeSec = (ms <= 0) ? 0 : (ms / 1000).floor();
    return Formatters.duration(safeSec);
  }

  String _formatSleepCountdown(int totalSec) {
    final s = totalSec.clamp(0, 86400);
    final mins = (s ~/ 60).toString().padLeft(2, '0');
    final secs = (s % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  Future<void> _showSleepTimerSheet(BuildContext context, MediaPlayerState ps) async {
    final notifier = ref.read(mediaPlayerProvider.notifier);
    final c = context.ytColors;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Sleep Timer',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Stops music playback & closes notification automatically.',
                  style: TextStyle(fontSize: 12.5, color: c.muted),
                ),
                const SizedBox(height: 12),
                for (final mins in [15, 30, 45, 60])
                  ListTile(
                    leading: const Icon(Icons.bedtime_outlined),
                    title: Text('$mins minutes'),
                    onTap: () {
                      notifier.setSleepTimerMinutes(mins);
                      Navigator.of(ctx).pop();
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.music_off_rounded),
                  title: const Text('End of current song'),
                  trailing: ps.sleepAfterTrack
                      ? Icon(Icons.check_circle_rounded, color: c.ink)
                      : null,
                  onTap: () {
                    notifier.setSleepAfterTrack(true);
                    Navigator.of(ctx).pop();
                  },
                ),
                if (ps.hasSleepTimer)
                  ListTile(
                    leading: Icon(Icons.close_rounded, color: c.danger),
                    title: Text(
                      'Turn Off Timer',
                      style: TextStyle(color: c.danger),
                    ),
                    onTap: () {
                      notifier.cancelSleepTimer();
                      Navigator.of(ctx).pop();
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildVideoActualRatioCanvas(MediaPlayerState ps) {
    final notifier = ref.read(mediaPlayerProvider.notifier);
    if (ps.errorMessage != null) {
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: Colors.white70,
                  size: 40,
                ),
                const SizedBox(height: 12),
                Text(
                  ps.errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 13.5),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white30),
                      ),
                      onPressed: () => notifier.close(),
                      icon: const Icon(Icons.close_rounded, size: 18),
                      label: const Text('Close'),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: () => notifier.retryCurrent(),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final texId = ps.textureId;
    if (texId == null) {
      final isRemote = ps.currentItem?.savedUri.startsWith('http') ?? false;
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        ps.isPlaying
                            ? Icons.desktop_windows_rounded
                            : Icons.play_circle_outline_rounded,
                        color: Colors.white70,
                        size: 52,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        ps.isPlaying
                            ? 'Playing in YT Flow Video Window'
                            : 'Desktop Video Paused',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Use the playback controls below to Play, Pause, Seek, Adjust Speed, or set a Sleep Timer.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white60, fontSize: 12),
                      ),
                    ],
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white,
                    ),
                    if (isRemote) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Connecting stream...',
                        style: TextStyle(color: Colors.white70, fontSize: 12.5),
                      ),
                    ],
                  ],
                ),
        ),
      );
    }

    final hasKnownSize = ps.videoWidth > 0 && ps.videoHeight > 0;
    final w = hasKnownSize
        ? ps.videoWidth.toDouble()
        : (ps.isPortraitVideo ? 900.0 : 1600.0);
    final h = hasKnownSize
        ? ps.videoHeight.toDouble()
        : (ps.isPortraitVideo ? 1600.0 : 900.0);

    final sizedTexture = SizedBox(
      width: w,
      height: h,
      child: Texture(textureId: texId),
    );

    return SizedBox.expand(
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.center,
              child: sizedTexture,
            ),
            if (ps.isLoading && !ps.isPlaying)
              Container(
                color: Colors.black45,
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white,
                    ),
                    if (ps.currentItem?.savedUri.startsWith('http') ?? false) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Buffering stream...',
                        style: TextStyle(color: Colors.white70, fontSize: 12.5),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _onVerticalDragStart(DragStartDetails details, double width) async {
    if (_controlsLocked) return;
    _gestureHudTimer?.cancel();
    final isRight = details.localPosition.dx >= width * 0.5;
    _verticalDragIsRight = isRight;
    if (isRight && _volumeLevel == null) {
      try {
        _volumeLevel = await NativeBridge.instance.getMediaVolume();
      } catch (_) {
        _volumeLevel = 0.5;
      }
    }
    if (!mounted) return;
    setState(() {
      _quickFeedbackLabel = null;
      _activeGesture =
          isRight ? _VideoGestureKind.volume : _VideoGestureKind.brightness;
    });
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_controlsLocked ||
        (_activeGesture != _VideoGestureKind.volume &&
            _activeGesture != _VideoGestureKind.brightness)) {
      return;
    }
    final deltaFraction = -details.delta.dy / 220.0;
    if (_verticalDragIsRight) {
      final cur = _volumeLevel ?? 0.5;
      final next = (cur + deltaFraction).clamp(0.0, 1.0);
      if ((next - cur).abs() > 0.001) {
        _volumeLevel = next;
        setState(() {});
        unawaited(
          NativeBridge.instance.setMediaVolume(next).catchError((_) => next),
        );
      }
    } else {
      final next = (_brightnessLevel + deltaFraction).clamp(0.02, 1.0);
      if ((next - _brightnessLevel).abs() > 0.001) {
        _brightnessLevel = next;
        setState(() {});
        unawaited(
          NativeBridge.instance
              .setWindowBrightness(next)
              .catchError((_) {}),
        );
      }
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_activeGesture != _VideoGestureKind.volume &&
        _activeGesture != _VideoGestureKind.brightness) {
      return;
    }
    _gestureHudTimer?.cancel();
    _gestureHudTimer = Timer(const Duration(milliseconds: 550), () {
      if (mounted) {
        setState(() => _activeGesture = _VideoGestureKind.none);
      }
    });
  }

  void _onHorizontalDragStart(DragStartDetails details, MediaPlayerState ps) {
    if (_controlsLocked || ps.durationMs <= 0) return;
    _gestureHudTimer?.cancel();
    setState(() {
      _quickFeedbackLabel = null;
      _activeGesture = _VideoGestureKind.seek;
      _seekOriginMs = ps.positionMs;
      _seekTargetMs = ps.positionMs;
      _horizontalDragAccumPx = 0.0;
    });
  }

  void _onHorizontalDragUpdate(
    DragUpdateDetails details,
    double width,
    MediaPlayerState ps,
  ) {
    if (_controlsLocked || _activeGesture != _VideoGestureKind.seek) return;
    _horizontalDragAccumPx += details.delta.dx;
    final windowMs = math.min(
      math.max((ps.durationMs * 0.25).round(), 45000),
      180000,
    );
    final deltaMs =
        ((_horizontalDragAccumPx / math.max(width, 1.0)) * windowMs).round();
    final target = (_seekOriginMs + deltaMs).clamp(0, ps.durationMs);
    setState(() {
      _seekTargetMs = target;
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (_activeGesture != _VideoGestureKind.seek) return;
    final target = _seekTargetMs;
    setState(() => _activeGesture = _VideoGestureKind.none);
    ref.read(mediaPlayerProvider.notifier).seekTo(target);
  }

  Widget _buildVideoGestureHud(MediaPlayerState ps) {
    if (_activeGesture == _VideoGestureKind.none &&
        _quickFeedbackLabel == null) {
      return const SizedBox.shrink();
    }

    if (_activeGesture == _VideoGestureKind.speedHold) {
      return Positioned(
        top: 26,
        left: 0,
        right: 0,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white24),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '2.0x Speed',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(width: 6),
                Icon(Icons.fast_forward_rounded, color: Colors.white, size: 17),
              ],
            ),
          ),
        ),
      );
    }

    if (_activeGesture == _VideoGestureKind.brightness ||
        _activeGesture == _VideoGestureKind.volume) {
      final isVol = _activeGesture == _VideoGestureKind.volume;
      final value = isVol ? (_volumeLevel ?? 0.5) : _brightnessLevel;
      final pct = (value * 100).round().clamp(0, 100);
      return Center(
        child: Container(
          width: 176,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    isVol
                        ? (pct == 0
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded)
                        : Icons.brightness_6_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${isVol ? 'Volume' : 'Brightness'} $pct%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: value.clamp(0.0, 1.0),
                  minHeight: 5,
                  backgroundColor: Colors.white24,
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_activeGesture == _VideoGestureKind.seek) {
      final deltaSec = ((_seekTargetMs - _seekOriginMs) / 1000).round();
      final prefix = deltaSec >= 0 ? '+' : '';
      return Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.82),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$prefix${deltaSec}s',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${_msLabel(_seekTargetMs)} / ${_msLabel(ps.durationMs)}',
                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white24),
        ),
        child: Text(
          _quickFeedbackLabel!,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _buildFullscreenVideoPlayer(BuildContext context, MediaPlayerState ps) {
    final notifier = ref.read(mediaPlayerProvider.notifier);
    final item = ps.currentItem!;
    final dur = ps.durationMs > 0 ? ps.durationMs.toDouble() : 1.0;
    final pos = (_scrubValueMs ?? ps.positionMs.toDouble()).clamp(0.0, dur);
    final screenW = MediaQuery.sizeOf(context).width;

    void onLongPressStartHandler(LongPressStartDetails _) {
      if (_controlsLocked) return;
      _preHoldSpeed = ps.speed;
      setState(() {
        _quickFeedbackLabel = null;
        _activeGesture = _VideoGestureKind.speedHold;
      });
      notifier.setSpeed(2.0);
    }

    void onLongPressEndHandler() {
      if (_activeGesture == _VideoGestureKind.speedHold) {
        setState(() => _activeGesture = _VideoGestureKind.none);
        notifier.setSpeed(_preHoldSpeed);
      }
    }

    return Material(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (_hudVisible) {
                _hideHudNow();
              } else {
                setState(() => _hudVisible = true);
                _resetHudTimer(ps);
              }
            },
            onDoubleTapDown: (details) {
              if (_controlsLocked) return;
              if (details.localPosition.dx < screenW * 0.4) {
                notifier.seekRelative(-10000);
                _flashGestureHud('↺ -10s');
              } else if (details.localPosition.dx > screenW * 0.6) {
                notifier.seekRelative(10000);
                _flashGestureHud('+10s ↻');
              } else {
                notifier.togglePlayPause();
              }
              if (_hudVisible) _resetHudTimer(ps);
            },
            onLongPressStart: onLongPressStartHandler,
            onLongPressEnd: (_) => onLongPressEndHandler(),
            onLongPressCancel: onLongPressEndHandler,
            onVerticalDragStart: (d) => _onVerticalDragStart(d, screenW),
            onVerticalDragUpdate: _onVerticalDragUpdate,
            onVerticalDragEnd: _onVerticalDragEnd,
            onHorizontalDragStart: (d) => _onHorizontalDragStart(d, ps),
            onHorizontalDragUpdate: (d) =>
                _onHorizontalDragUpdate(d, screenW, ps),
            onHorizontalDragEnd: _onHorizontalDragEnd,
            child: _buildVideoActualRatioCanvas(ps),
          ),
          _buildVideoGestureHud(ps),
          if (_hudVisible && _controlsLocked)
            Positioned(
              top: 18,
              right: 18,
              child: SafeArea(
                child: IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                  ),
                  tooltip: 'Unlock controls',
                  onPressed: () {
                    setState(() => _controlsLocked = false);
                    _resetHudTimer(ps);
                  },
                  icon: const Icon(Icons.lock_open_rounded),
                ),
              ),
            ),
          if (_hudVisible && !_controlsLocked)
            Positioned.fill(
              child: GestureDetector(
                // Dedicated tap handler without doubleTap so touching the display hides controls in 0ms.
                behavior: HitTestBehavior.opaque,
                onTap: _hideHudNow,
                onLongPressStart: onLongPressStartHandler,
                onLongPressEnd: (_) => onLongPressEndHandler(),
                onLongPressCancel: onLongPressEndHandler,
                onVerticalDragStart: (d) => _onVerticalDragStart(d, screenW),
                onVerticalDragUpdate: _onVerticalDragUpdate,
                onVerticalDragEnd: _onVerticalDragEnd,
                onHorizontalDragStart: (d) => _onHorizontalDragStart(d, ps),
                onHorizontalDragUpdate: (d) =>
                    _onHorizontalDragUpdate(d, screenW, ps),
                onHorizontalDragEnd: _onHorizontalDragEnd,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xB8000000),
                        Color(0x14000000),
                        Color(0xC8000000),
                      ],
                    ),
                  ),
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Close video player',
                                onPressed: notifier.close,
                                icon: const Icon(
                                  Icons.arrow_back_rounded,
                                  color: Colors.white,
                                  size: 26,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () {
                                  _cycleSpeed(ps);
                                  _resetHudTimer(ps);
                                },
                                child: Text(
                                  '${ps.speed}x',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Lock screen controls',
                                onPressed: () {
                                  _hudHideTimer?.cancel();
                                  setState(() => _controlsLocked = true);
                                },
                                icon: const Icon(
                                  Icons.lock_outline_rounded,
                                  color: Colors.white,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Open with external player',
                                onPressed: () {
                                  notifier.pause();
                                  ref
                                      .read(downloadsProvider.notifier)
                                      .openItem(item);
                                },
                                icon: const Icon(
                                  Icons.open_in_new_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (ps.queue.length > 1)
                                  IconButton(
                                    tooltip: 'Previous video',
                                    onPressed: () {
                                      notifier.playPrevious();
                                      _resetHudTimer(ps);
                                    },
                                    icon: const Icon(
                                      Icons.skip_previous_rounded,
                                      color: Colors.white,
                                      size: 34,
                                    ),
                                  ),
                                const SizedBox(width: 8),
                                IconButton(
                                  tooltip: 'Back 10s',
                                  onPressed: () {
                                    notifier.seekRelative(-10000);
                                    _resetHudTimer(ps);
                                  },
                                  icon: const Icon(
                                    Icons.replay_10_rounded,
                                    color: Colors.white,
                                    size: 34,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Container(
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                  child: IconButton(
                                    padding: const EdgeInsets.all(14),
                                    onPressed: () {
                                      notifier.togglePlayPause();
                                      _resetHudTimer(ps);
                                    },
                                    icon: Icon(
                                      ps.isPlaying
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      color: Colors.black,
                                      size: 34,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                IconButton(
                                  tooltip: 'Forward 10s',
                                  onPressed: () {
                                    notifier.seekRelative(10000);
                                    _resetHudTimer(ps);
                                  },
                                  icon: const Icon(
                                    Icons.forward_10_rounded,
                                    color: Colors.white,
                                    size: 34,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (ps.queue.length > 1)
                                  IconButton(
                                    tooltip: 'Next video',
                                    onPressed: () {
                                      notifier.playNext();
                                      _resetHudTimer(ps);
                                    },
                                    icon: const Icon(
                                      Icons.skip_next_rounded,
                                      color: Colors.white,
                                      size: 34,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  activeTrackColor: Colors.white,
                                  inactiveTrackColor: Colors.white24,
                                  thumbColor: Colors.white,
                                  trackHeight: 3,
                                ),
                                child: Slider(
                                  value: pos,
                                  min: 0,
                                  max: dur,
                                  onChanged: (v) {
                                    _hudHideTimer?.cancel();
                                    setState(() => _scrubValueMs = v);
                                  },
                                  onChangeEnd: (v) {
                                    setState(() => _scrubValueMs = null);
                                    notifier.seekTo(v.toInt());
                                    _resetHudTimer(ps);
                                  },
                                ),
                              ),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '${_msLabel(pos.toInt())} / ${_msLabel(ps.durationMs)}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  const Flexible(
                                    child: Text(
                                      'L: Brightness • R: Volume • Slide: Seek • Hold: 2x',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Colors.white60,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAudioMiniBar(BuildContext context, MediaPlayerState ps) {
    final c = context.ytColors;
    final item = ps.currentItem!;
    final notifier = ref.read(mediaPlayerProvider.notifier);
    final musicQueue = ps.queue.where((e) => e.isPlayableAudio).toList();
    final progress = (ps.durationMs > 0)
        ? (ps.positionMs / ps.durationMs).clamp(0.0, 1.0)
        : 0.0;

    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 0,
      child: InkWell(
        onTap: notifier.expand,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: c.cardBorder, width: 1),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(
                value: ps.isLoading ? null : progress,
                minHeight: 2.5,
                backgroundColor: c.softSurface,
                valueColor: AlwaysStoppedAnimation<Color>(c.ink),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: Row(
                  children: [
                    _AudioArtworkBox(
                      item: item,
                      embeddedBytes: ps.embeddedArtwork,
                      size: 44,
                      radius: 10,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${item.uploader} • ${item.format}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    if (musicQueue.length > 1)
                      IconButton(
                        tooltip: 'Previous track',
                        visualDensity: VisualDensity.compact,
                        onPressed: notifier.playPrevious,
                        icon: Icon(Icons.skip_previous_rounded, color: c.ink),
                      ),
                    IconButton(
                      tooltip: ps.isPlaying ? 'Pause' : 'Play',
                      visualDensity: VisualDensity.compact,
                      onPressed: notifier.togglePlayPause,
                      icon: Icon(
                        ps.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: c.ink,
                      ),
                    ),
                    if (musicQueue.length > 1)
                      IconButton(
                        tooltip: 'Next track',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => notifier.playNext(),
                        icon: Icon(Icons.skip_next_rounded, color: c.ink),
                      ),
                    IconButton(
                      tooltip: 'Close player',
                      visualDensity: VisualDensity.compact,
                      onPressed: notifier.close,
                      icon: Icon(Icons.close_rounded, size: 19, color: c.muted),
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

  Widget _buildMinimalMusicPlayer(BuildContext context, MediaPlayerState ps) {
    final c = context.ytColors;
    final notifier = ref.read(mediaPlayerProvider.notifier);
    final item = ps.currentItem!;
    final musicQueue = ps.queue.where((e) => e.isPlayableAudio).toList();
    final dur = ps.durationMs > 0 ? ps.durationMs.toDouble() : 1.0;
    final pos = (_scrubValueMs ?? ps.positionMs.toDouble()).clamp(0.0, dur);

    final repeatIcon = switch (ps.repeatMode) {
      AudioRepeatMode.off => Icons.repeat_rounded,
      AudioRepeatMode.all => Icons.repeat_rounded,
      AudioRepeatMode.one => Icons.repeat_one_rounded,
    };

    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Minimize Music Player',
                    onPressed: notifier.minimize,
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          'NOW PLAYING',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            color: c.muted,
                          ),
                        ),
                        Text(
                          '${item.format} • ${item.qualityLabel}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Sleep Timer',
                    onPressed: () => _showSleepTimerSheet(context, ps),
                    icon: Icon(
                      ps.hasSleepTimer
                          ? Icons.bedtime_rounded
                          : Icons.bedtime_outlined,
                      size: 21,
                      color: ps.hasSleepTimer ? c.ink : c.muted,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open with external player',
                    onPressed: () {
                      notifier.pause();
                      ref.read(downloadsProvider.notifier).openItem(item);
                    },
                    icon: const Icon(Icons.open_in_new_rounded, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Close player',
                    onPressed: notifier.close,
                    icon: const Icon(Icons.close_rounded, size: 22),
                  ),
                ],
              ),
            ),
            if (ps.hasSleepTimer)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: ActionChip(
                  avatar: Icon(Icons.bedtime_rounded, size: 15, color: c.ink),
                  label: Text(
                    ps.sleepAfterTrack
                        ? 'Sleep after this song'
                        : 'Sleep in ${_formatSleepCountdown(ps.sleepRemainingSeconds ?? 0)}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  onPressed: () => _showSleepTimerSheet(context, ps),
                ),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
                children: [
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(color: c.cardBorder),
                      ),
                      child: _AudioArtworkBox(
                        item: item,
                        embeddedBytes: ps.embeddedArtwork,
                        size: 206,
                        radius: 22,
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    item.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: c.ink,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.uploader,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: c.muted),
                  ),
                  if (ps.errorMessage != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      ps.errorMessage!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: c.danger),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Slider(
                    value: pos,
                    min: 0,
                    max: dur,
                    onChanged: (v) => setState(() => _scrubValueMs = v),
                    onChangeEnd: (v) {
                      setState(() => _scrubValueMs = null);
                      notifier.seekTo(v.toInt());
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _msLabel(pos.toInt()),
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                        Text(
                          _msLabel(ps.durationMs),
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        tooltip: 'Shuffle',
                        onPressed: notifier.toggleShuffle,
                        icon: Icon(
                          Icons.shuffle_rounded,
                          color: ps.shuffle ? c.ink : c.muted,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Previous song',
                        onPressed: notifier.playPrevious,
                        icon: Icon(
                          Icons.skip_previous_rounded,
                          size: 34,
                          color: c.ink,
                        ),
                      ),
                      FilledButton(
                        onPressed: notifier.togglePlayPause,
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(18),
                          minimumSize: const Size(66, 66),
                        ),
                        child: ps.isLoading
                            ? const SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                ),
                              )
                            : Icon(
                                ps.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 34,
                              ),
                      ),
                      IconButton(
                        tooltip: 'Next song',
                        onPressed: () => notifier.playNext(),
                        icon: Icon(
                          Icons.skip_next_rounded,
                          size: 34,
                          color: c.ink,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Repeat (${ps.repeatMode.name})',
                        onPressed: notifier.cycleRepeatMode,
                        icon: Icon(
                          repeatIcon,
                          color: ps.repeatMode == AudioRepeatMode.off
                              ? c.muted
                              : c.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _cycleSpeed(ps),
                        icon: const Icon(Icons.speed_rounded, size: 16),
                        label: Text('Speed ${ps.speed}x'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => notifier.seekRelative(-10000),
                        icon: const Icon(Icons.replay_10_rounded, size: 16),
                        label: const Text('-10s'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => notifier.seekRelative(10000),
                        icon: const Icon(Icons.forward_10_rounded, size: 16),
                        label: const Text('+10s'),
                      ),
                    ],
                  ),
                  if (musicQueue.length > 1) ...[
                    const SizedBox(height: 22),
                    Text(
                      'Music Library Queue (${musicQueue.length})',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final entry in musicQueue)
                      _QueueRowTile(
                        entry: entry,
                        active: entry.id == item.id,
                        onTap: () => notifier.openItem(entry, musicQueue),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<MediaPlayerState>(mediaPlayerProvider, (prev, next) {
      final isVideo = next.isActive && (next.currentItem?.isPlayableVideo ?? false);
      if (!isVideo) {
        _hudHideTimer?.cancel();
        return;
      }
      if (next.currentItem?.id != prev?.currentItem?.id) {
        _controlsLocked = false;
        _hudVisible = true;
        if (next.isPlaying) {
          _resetHudTimer(next);
        } else {
          _hudHideTimer?.cancel();
        }
        return;
      }
      if (next.isPlaying && !(prev?.isPlaying ?? false)) {
        if (_hudVisible) {
          _resetHudTimer(next);
        }
      } else if (!next.isPlaying && (prev?.isPlaying ?? false)) {
        _hudHideTimer?.cancel();
      }
    });

    final ps = ref.watch(mediaPlayerProvider);
    if (!ps.isActive || ps.currentItem == null) {
      return const SizedBox.shrink();
    }

    if (ps.currentItem!.isImage) {
      return const SizedBox.shrink();
    }

    if (ps.currentItem!.isPlayableVideo) {
      return Positioned.fill(child: _buildFullscreenVideoPlayer(context, ps));
    }

    if (ps.displayMode == PlayerDisplayMode.mini) {
      return _buildAudioMiniBar(context, ps);
    }

    return Positioned.fill(child: _buildMinimalMusicPlayer(context, ps));
  }
}

class _AudioArtworkBox extends StatelessWidget {
  final DownloadItem item;
  final Uint8List? embeddedBytes;
  final double size;
  final double radius;

  const _AudioArtworkBox({
    required this.item,
    required this.embeddedBytes,
    required this.size,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    Widget fallback() => Container(
          width: size,
          height: size,
          color: c.softSurface,
          child: Icon(
            Icons.music_note_rounded,
            size: size * 0.44,
            color: c.ink,
          ),
        );

    Widget child;
    if (embeddedBytes != null && embeddedBytes!.isNotEmpty) {
      child = Image.memory(
        embeddedBytes!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback(),
      );
    } else {
      child = SizedBox(
        width: size,
        height: size,
        child: CachedMediaThumb(
          item: item,
          fallbackBuilder: (_) => fallback(),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: child,
    );
  }
}

class _QueueRowTile extends StatelessWidget {
  final DownloadItem entry;
  final bool active;
  final VoidCallback onTap;

  const _QueueRowTile({
    required this.entry,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: active ? c.ink : c.cardBorder,
            width: active ? 1.5 : 1,
          ),
        ),
        tileColor: active ? c.softSurface : Theme.of(context).colorScheme.surface,
        leading: Icon(
          active ? Icons.equalizer_rounded : Icons.music_note_rounded,
          color: c.ink,
          size: 20,
        ),
        title: Text(
          entry.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: c.ink,
          ),
        ),
        subtitle: Text(
          '${entry.uploader} • ${entry.qualityLabel}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11.5, color: c.muted),
        ),
        onTap: onTap,
      ),
    );
  }
}
