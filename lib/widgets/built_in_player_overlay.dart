import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../models/download_item.dart';
import '../providers/downloads_provider.dart';
import '../providers/media_player_provider.dart';

/// Renders either the docked 16:9 / Audio Mini Player bar or the full Theater / Music Player view.
/// Always mounts at most one Flutter [Texture] widget for the active native video session.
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

  @override
  void dispose() {
    _hudHideTimer?.cancel();
    super.dispose();
  }

  void _resetHudTimer(MediaPlayerState ps) {
    _hudHideTimer?.cancel();
    if (ps.displayMode == PlayerDisplayMode.fullscreen &&
        ps.isPlaying &&
        !_controlsLocked) {
      _hudHideTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) {
          setState(() => _hudVisible = false);
        }
      });
    }
  }

  void _cycleSpeed(MediaPlayerState ps) {
    final notifier = ref.read(mediaPlayerProvider.notifier);
    final idx = _speedSteps.indexWhere((s) => (s - ps.speed).abs() < 0.05);
    final next = _speedSteps[(idx + 1) % _speedSteps.length];
    notifier.setSpeed(next);
  }

  String _aspectLabel(VideoAspectPreset preset) {
    return switch (preset) {
      VideoAspectPreset.ratio16x9 => '16:9',
      VideoAspectPreset.nativeFit => 'Original',
      VideoAspectPreset.fillCrop => 'Fill',
    };
  }

  String _msLabel(int ms) {
    final safeSec = (ms <= 0) ? 0 : (ms / 1000).floor();
    return Formatters.duration(safeSec);
  }

  Widget _buildVideoCanvas(MediaPlayerState ps, {required bool isMini}) {
    final texId = ps.textureId;
    if (texId == null) {
      return Center(
        child: ps.errorMessage != null
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      color: Colors.white70,
                      size: 32,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      ps.errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                    ),
                  ],
                ),
              )
            : const CircularProgressIndicator(
                strokeWidth: 2.2,
                color: Colors.white,
              ),
      );
    }

    final nativeRatio = ps.nativeAspectRatio;
    final fit = isMini
        ? (nativeRatio >= 1.2 ? BoxFit.cover : BoxFit.contain)
        : switch (ps.aspectPreset) {
            VideoAspectPreset.ratio16x9 =>
              nativeRatio >= 1.2 ? BoxFit.cover : BoxFit.contain,
            VideoAspectPreset.nativeFit => BoxFit.contain,
            VideoAspectPreset.fillCrop => BoxFit.cover,
          };

    final sizedTexture = SizedBox(
      width: (ps.videoWidth > 0 ? ps.videoWidth : 1600).toDouble(),
      height: (ps.videoHeight > 0 ? ps.videoHeight : 900).toDouble(),
      child: Texture(textureId: texId),
    );

    if (isMini || ps.aspectPreset == VideoAspectPreset.ratio16x9) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: Colors.black,
          child: ClipRect(
            child: FittedBox(
              fit: fit,
              child: sizedTexture,
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: Colors.black,
      child: ClipRect(
        child: FittedBox(
          fit: fit,
          child: sizedTexture,
        ),
      ),
    );
  }

  Widget _buildMiniBar(BuildContext context, MediaPlayerState ps) {
    final c = context.ytColors;
    final item = ps.currentItem!;
    final notifier = ref.read(mediaPlayerProvider.notifier);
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
                    if (item.isVideo)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 88,
                          height: 49.5, // Exact 16:9 mini window
                          child: _buildVideoCanvas(ps, isMini: true),
                        ),
                      )
                    else
                      _AudioArtworkBox(
                        item: item,
                        embeddedBytes: ps.embeddedArtwork,
                        size: 46,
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
                            item.isVideo
                                ? '16:9 Mini • ${_msLabel(ps.positionMs)} / ${_msLabel(ps.durationMs)}'
                                : '${item.uploader} • ${item.format}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    if (!item.isVideo && ps.queue.length > 1)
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
                    if (!item.isVideo && ps.queue.length > 1)
                      IconButton(
                        tooltip: 'Next track',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => notifier.playNext(),
                        icon: Icon(Icons.skip_next_rounded, color: c.ink),
                      ),
                    IconButton(
                      tooltip: 'Expand player',
                      visualDensity: VisualDensity.compact,
                      onPressed: notifier.expand,
                      icon: Icon(Icons.open_in_full_rounded, size: 18, color: c.muted),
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

  Widget _buildFullscreenVideo(BuildContext context, MediaPlayerState ps) {
    final notifier = ref.read(mediaPlayerProvider.notifier);
    final item = ps.currentItem!;
    final dur = ps.durationMs > 0 ? ps.durationMs.toDouble() : 1.0;
    final pos = (_scrubValueMs ?? ps.positionMs.toDouble()).clamp(0.0, dur);

    return ColoredBox(
      color: Colors.black,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _hudVisible = !_hudVisible);
          _resetHudTimer(ps);
        },
        onDoubleTapDown: (details) {
          if (_controlsLocked) return;
          final w = MediaQuery.sizeOf(context).width;
          if (details.localPosition.dx < w * 0.4) {
            notifier.seekRelative(-10000);
          } else if (details.localPosition.dx > w * 0.6) {
            notifier.seekRelative(10000);
          } else {
            notifier.togglePlayPause();
          }
          _resetHudTimer(ps);
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(child: _buildVideoCanvas(ps, isMini: false)),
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
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xB3000000),
                      Color(0x22000000),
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
                              tooltip: 'Exit fullscreen',
                              onPressed: notifier.exitFullscreen,
                              icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                color: Colors.white,
                                size: 28,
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
                                notifier.cycleAspectPreset();
                                _resetHudTimer(ps);
                              },
                              child: Text(
                                _aspectLabel(ps.aspectPreset),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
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
                              onPressed: () =>
                                  setState(() => _controlsLocked = true),
                              icon: const Icon(
                                Icons.lock_outline_rounded,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (ps.queue.length > 1)
                              IconButton(
                                tooltip: 'Previous video',
                                onPressed: notifier.playPrevious,
                                icon: const Icon(
                                  Icons.skip_previous_rounded,
                                  color: Colors.white,
                                  size: 34,
                                ),
                              ),
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: 'Back 10s',
                              onPressed: () => notifier.seekRelative(-10000),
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
                              onPressed: () => notifier.seekRelative(10000),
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
                                onPressed: () => notifier.playNext(),
                                icon: const Icon(
                                  Icons.skip_next_rounded,
                                  color: Colors.white,
                                  size: 34,
                                ),
                              ),
                          ],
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
                                IconButton(
                                  tooltip: 'Exit fullscreen',
                                  onPressed: notifier.exitFullscreen,
                                  icon: const Icon(
                                    Icons.fullscreen_exit_rounded,
                                    color: Colors.white,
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
          ],
        ),
      ),
    );
  }

  Widget _buildTheaterVideo(BuildContext context, MediaPlayerState ps) {
    final c = context.ytColors;
    final notifier = ref.read(mediaPlayerProvider.notifier);
    final item = ps.currentItem!;
    final dur = ps.durationMs > 0 ? ps.durationMs.toDouble() : 1.0;
    final pos = (_scrubValueMs ?? ps.positionMs.toDouble()).clamp(0.0, dur);

    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Minimize to 16:9 Mini Player',
                    onPressed: notifier.minimize,
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 26),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'YT Flow Player',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        Text(
                          '${item.qualityLabel} • ${_aspectLabel(ps.aspectPreset)} Mode',
                          style: TextStyle(fontSize: 11.5, color: c.muted),
                        ),
                      ],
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
            // Crisp 16:9 video canvas
            Container(
              color: Colors.black,
              width: double.infinity,
              child: AspectRatio(
                aspectRatio: ps.aspectPreset == VideoAspectPreset.ratio16x9
                    ? 16 / 9
                    : ps.nativeAspectRatio.clamp(0.5, 2.5),
                child: GestureDetector(
                  onDoubleTapDown: (d) {
                    final w = MediaQuery.sizeOf(context).width;
                    if (d.localPosition.dx < w * 0.4) {
                      notifier.seekRelative(-10000);
                    } else if (d.localPosition.dx > w * 0.6) {
                      notifier.seekRelative(10000);
                    } else {
                      notifier.togglePlayPause();
                    }
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildVideoCanvas(ps, isMini: false),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Material(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(8),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: notifier.cycleAspectPreset,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  child: Text(
                                    _aspectLabel(ps.aspectPreset),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Material(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(8),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: notifier.enterFullscreen,
                                child: const Padding(
                                  padding: EdgeInsets.all(6),
                                  child: Icon(
                                    Icons.fullscreen_rounded,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                children: [
                  Text(
                    item.title,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${item.uploader} • ${item.format}',
                    style: TextStyle(fontSize: 12.5, color: c.muted),
                  ),
                  const SizedBox(height: 12),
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
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'Previous video',
                        onPressed: ps.queue.length > 1 ? notifier.playPrevious : null,
                        icon: const Icon(Icons.skip_previous_rounded, size: 30),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Back 10s',
                        onPressed: () => notifier.seekRelative(-10000),
                        icon: const Icon(Icons.replay_10_rounded, size: 28),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: notifier.togglePlayPause,
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(16),
                          minimumSize: const Size(56, 56),
                        ),
                        child: Icon(
                          ps.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 30,
                        ),
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        tooltip: 'Forward 10s',
                        onPressed: () => notifier.seekRelative(10000),
                        icon: const Icon(Icons.forward_10_rounded, size: 28),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Next video',
                        onPressed: ps.queue.length > 1
                            ? () => notifier.playNext()
                            : null,
                        icon: const Icon(Icons.skip_next_rounded, size: 30),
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
                        onPressed: notifier.cycleAspectPreset,
                        icon: const Icon(Icons.aspect_ratio_rounded, size: 17),
                        label: Text('Ratio: ${_aspectLabel(ps.aspectPreset)}'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _cycleSpeed(ps),
                        icon: const Icon(Icons.speed_rounded, size: 17),
                        label: Text('Speed: ${ps.speed}x'),
                      ),
                      OutlinedButton.icon(
                        onPressed: notifier.minimize,
                        icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 17),
                        label: const Text('Mini 16:9'),
                      ),
                      OutlinedButton.icon(
                        onPressed: notifier.enterFullscreen,
                        icon: const Icon(Icons.fullscreen_rounded, size: 18),
                        label: const Text('Fullscreen'),
                      ),
                    ],
                  ),
                  if (ps.queue.length > 1) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Downloaded Videos (${ps.queue.length})',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final entry in ps.queue)
                      _QueueRowTile(
                        entry: entry,
                        active: entry.id == item.id,
                        onTap: () => notifier.openItem(entry, ps.queue),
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

  Widget _buildMinimalMusicPlayer(BuildContext context, MediaPlayerState ps) {
    final c = context.ytColors;
    final notifier = ref.read(mediaPlayerProvider.notifier);
    final item = ps.currentItem!;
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
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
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
                        size: 210,
                        radius: 22,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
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
                  const SizedBox(height: 20),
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
                  const SizedBox(height: 14),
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
                  const SizedBox(height: 18),
                  Center(
                    child: Wrap(
                      spacing: 8,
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
                  ),
                  if (ps.queue.length > 1) ...[
                    const SizedBox(height: 22),
                    Text(
                      'Music Library Queue (${ps.queue.length})',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final entry in ps.queue)
                      _QueueRowTile(
                        entry: entry,
                        active: entry.id == item.id,
                        onTap: () => notifier.openItem(entry, ps.queue),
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
    final ps = ref.watch(mediaPlayerProvider);
    if (!ps.isActive || ps.currentItem == null) {
      return const SizedBox.shrink();
    }

    if (ps.displayMode == PlayerDisplayMode.mini) {
      return _buildMiniBar(context, ps);
    }

    if (ps.currentItem!.isAudio) {
      return Positioned.fill(child: _buildMinimalMusicPlayer(context, ps));
    }

    if (ps.displayMode == PlayerDisplayMode.fullscreen) {
      return Positioned.fill(child: _buildFullscreenVideo(context, ps));
    }

    return Positioned.fill(child: _buildTheaterVideo(context, ps));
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
    } else if (item.thumbnailUrl.isNotEmpty) {
      child = Image.network(
        item.thumbnailUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback(),
      );
    } else {
      child = fallback();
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
        tileColor:
            active ? c.softSurface : Theme.of(context).colorScheme.surface,
        leading: Icon(
          active
              ? Icons.equalizer_rounded
              : (entry.isAudio
                  ? Icons.music_note_rounded
                  : Icons.play_circle_outline_rounded),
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
