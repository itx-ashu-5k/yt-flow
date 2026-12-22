import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../models/download_item.dart';
import '../services/thumb_cache_service.dart';

/// Displays an offline-cached thumbnail / embedded album artwork for a
/// [DownloadItem] or a network image URL with smooth loading and fallback state.
class CachedMediaThumb extends StatefulWidget {
  final DownloadItem? item;
  final String? networkUrl;
  final BoxFit fit;
  final WidgetBuilder fallbackBuilder;

  const CachedMediaThumb({
    super.key,
    this.item,
    this.networkUrl,
    this.fit = BoxFit.cover,
    required this.fallbackBuilder,
  });

  @override
  State<CachedMediaThumb> createState() => _CachedMediaThumbState();
}

class _CachedMediaThumbState extends State<CachedMediaThumb> {
  Future<Uint8List?>? _future;
  Uint8List? _syncBytes;

  String get _cacheKey {
    final item = widget.item;
    if (item != null) {
      return item.id.isNotEmpty ? item.id : item.thumbnailUrl;
    }
    final url = widget.networkUrl?.trim() ?? '';
    return url.isNotEmpty ? 'url:$url' : '';
  }

  @override
  void initState() {
    super.initState();
    _resolveThumb();
  }

  @override
  void didUpdateWidget(covariant CachedMediaThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item?.id != widget.item?.id ||
        oldWidget.item?.thumbnailUrl != widget.item?.thumbnailUrl ||
        oldWidget.item?.savedUri != widget.item?.savedUri ||
        oldWidget.item?.status != widget.item?.status ||
        oldWidget.networkUrl != widget.networkUrl) {
      _resolveThumb();
    }
  }

  void _resolveThumb() {
    final key = _cacheKey;
    if (key.isEmpty) {
      _syncBytes = null;
      _future = null;
      return;
    }
    _syncBytes = ThumbCacheService.instance.getMemoryHit(key);
    if (_syncBytes != null) {
      _future = null;
      return;
    }
    if (widget.item != null) {
      _future = ThumbCacheService.instance.getOrFetchForItem(widget.item!);
    } else if ((widget.networkUrl ?? '').trim().isNotEmpty) {
      _future = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_syncBytes != null) {
      return Image.memory(
        _syncBytes!,
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (ctx, _, _) => widget.fallbackBuilder(ctx),
      );
    }

    if (widget.item != null && _future != null) {
      return FutureBuilder<Uint8List?>(
        future: _future,
        builder: (context, snap) {
          final bytes = snap.data;
          if (bytes != null && bytes.isNotEmpty) {
            return Image.memory(
              bytes,
              fit: widget.fit,
              gaplessPlayback: true,
              errorBuilder: (ctx, _, _) => widget.fallbackBuilder(ctx),
            );
          }
          if (snap.connectionState == ConnectionState.waiting) {
            return _LoadingThumbPlaceholder(
              child: widget.fallbackBuilder(context),
            );
          }
          return widget.fallbackBuilder(context);
        },
      );
    }

    final url = widget.networkUrl?.trim() ?? '';
    if (url.isNotEmpty) {
      return Image.network(
        url,
        fit: widget.fit,
        loadingBuilder: (ctx, child, progress) {
          if (progress == null) return child;
          return _LoadingThumbPlaceholder(
            child: widget.fallbackBuilder(ctx),
          );
        },
        errorBuilder: (ctx, _, _) => widget.fallbackBuilder(ctx),
      );
    }

    return widget.fallbackBuilder(context);
  }
}

class _LoadingThumbPlaceholder extends StatelessWidget {
  final Widget child;

  const _LoadingThumbPlaceholder({required this.child});

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(opacity: 0.45, child: child),
        Container(color: c.softSurface.withValues(alpha: 0.25)),
      ],
    );
  }
}
