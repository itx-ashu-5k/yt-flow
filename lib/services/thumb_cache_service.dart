import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/download_item.dart';
import 'native_bridge.dart';

/// Offline local thumbnail & embedded album artwork cache service.
/// Stores fetched thumbnails in `<appSupportDir>/thumbs/` and keeps a bounded
/// in-memory LRU cache so library cards, Files tab, and queue items render
/// reliably even offline or after remote CDN links expire.
class ThumbCacheService {
  ThumbCacheService._();
  static final ThumbCacheService instance = ThumbCacheService._();

  static const int _maxMemoryEntries = 140;
  static const int _maxThumbBytes = 2 * 1024 * 1024;
  static const String _chromeUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  final LinkedHashMap<String, Uint8List> _mem =
      LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List?>> _inFlight = {};

  Directory? _cacheDirOverride;

  void setCacheDirForTesting(Directory? dir) {
    _cacheDirOverride = dir;
    _mem.clear();
  }

  /// Returns an immediate in-memory cached image if already loaded.
  Uint8List? getMemoryHit(String cacheKey) {
    if (cacheKey.isEmpty) return null;
    final hit = _mem.remove(cacheKey);
    if (hit != null) {
      _mem[cacheKey] = hit;
    }
    return hit;
  }

  Future<Directory?> _thumbsDir() async {
    try {
      final base = _cacheDirOverride ?? await getApplicationSupportDirectory();
      final dir = Directory(p.join(base.path, 'thumbs'));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  String _safeFileName(String key) {
    final clean = key.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    if (clean.length <= 64 && clean.isNotEmpty) return '$clean.jpg';
    var hash = 2166136261;
    for (final unit in key.codeUnits) {
      hash ^= unit;
      hash = (hash * 16777619) & 0x7FFFFFFF;
    }
    final prefix = clean.isEmpty ? 'thumb' : clean.substring(0, 24);
    return '${prefix}_${hash.toRadixString(16)}.jpg';
  }

  void _putMem(String key, Uint8List bytes) {
    if (key.isEmpty || bytes.isEmpty) return;
    _mem.remove(key);
    _mem[key] = bytes;
    while (_mem.length > _maxMemoryEntries) {
      _mem.remove(_mem.keys.first);
    }
  }

  /// Resolves thumbnail bytes for a downloaded/queued item using:
  /// 1) Memory LRU -> 2) Local cached file -> 3) Embedded media artwork -> 4) HTTPS fetch.
  Future<Uint8List?> getOrFetchForItem(DownloadItem item) async {
    final key = item.id.isNotEmpty ? item.id : item.thumbnailUrl;
    if (key.isEmpty) return null;

    final memHit = getMemoryHit(key);
    if (memHit != null) return memHit;

    final existing = _inFlight[key];
    if (existing != null) return existing;

    final future = _loadItemThumb(key, item).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }

  Future<Uint8List?> _loadItemThumb(String key, DownloadItem item) async {
    final dir = await _thumbsDir();
    File? diskFile;
    if (dir != null) {
      diskFile = File(p.join(dir.path, _safeFileName(key)));
      try {
        if (await diskFile.exists()) {
          final bytes = await diskFile.readAsBytes();
          if (bytes.length > 32) {
            _putMem(key, bytes);
            return bytes;
          }
        }
      } catch (_) {}
    }

    // Completed local audio/video: try extracting embedded artwork/frame first.
    if (item.status == DownloadStatus.completed &&
        item.savedUri.isNotEmpty &&
        !item.isImage) {
      try {
        final embedded = await NativeBridge.instance.getMediaArtwork(
          item.savedUri,
        );
        if (embedded != null && embedded.length > 32) {
          _putMem(key, embedded);
          await _writeQuiet(diskFile, embedded);
          return embedded;
        }
      } catch (_) {}
    }

    if (item.thumbnailUrl.startsWith('http://') ||
        item.thumbnailUrl.startsWith('https://')) {
      final fetched = await _fetchUrlBytes(item.thumbnailUrl);
      if (fetched != null && fetched.length > 32) {
        _putMem(key, fetched);
        await _writeQuiet(diskFile, fetched);
        return fetched;
      }
    }

    return null;
  }

  /// Fetches and caches a remote thumbnail URL by URL key (for search/preview cards).
  Future<Uint8List?> getOrFetchUrl(String url) async {
    final trimmed = url.trim();
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return null;
    }

    final key = 'url:$trimmed';
    final memHit = getMemoryHit(key);
    if (memHit != null) return memHit;

    final existing = _inFlight[key];
    if (existing != null) return existing;

    final future = () async {
      final dir = await _thumbsDir();
      File? diskFile;
      if (dir != null) {
        diskFile = File(p.join(dir.path, _safeFileName(key)));
        try {
          if (await diskFile.exists()) {
            final bytes = await diskFile.readAsBytes();
            if (bytes.length > 32) {
              _putMem(key, bytes);
              return bytes;
            }
          }
        } catch (_) {}
      }
      final fetched = await _fetchUrlBytes(trimmed);
      if (fetched != null && fetched.length > 32) {
        _putMem(key, fetched);
        await _writeQuiet(diskFile, fetched);
        return fetched;
      }
      return null;
    }()
        .whenComplete(() => _inFlight.remove(key));

    _inFlight[key] = future;
    return future;
  }

  /// Warms local disk thumbnail cache right after a download completes.
  Future<void> precacheForItem(DownloadItem item) async {
    if (item.thumbnailUrl.isEmpty && item.savedUri.isEmpty) return;
    await getOrFetchForItem(item);
  }

  Future<void> deleteForId(String id) async {
    if (id.isEmpty) return;
    _mem.remove(id);
    final dir = await _thumbsDir();
    if (dir == null) return;
    try {
      final f = File(p.join(dir.path, _safeFileName(id)));
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  Future<void> clearAll() async {
    _mem.clear();
    final dir = await _thumbsDir();
    if (dir == null) return;
    try {
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          await entity.delete(recursive: true);
        }
      }
    } catch (_) {}
  }

  Future<void> _writeQuiet(File? file, Uint8List bytes) async {
    if (file == null || bytes.isEmpty) return;
    try {
      await file.writeAsBytes(bytes, flush: false);
    } catch (_) {}
  }

  Future<Uint8List?> _fetchUrlBytes(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 7));
      req.headers.set(HttpHeaders.userAgentHeader, _chromeUa);
      final resp = await req.close().timeout(const Duration(seconds: 8));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        await resp.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(const Duration(seconds: 8))) {
        builder.add(chunk);
        if (builder.length > _maxThumbBytes) {
          return null;
        }
      }
      final bytes = builder.takeBytes();
      return bytes.length > 32 ? bytes : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
