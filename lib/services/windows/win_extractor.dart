import 'dart:convert';
import 'dart:io';

import 'win_cookie_store.dart';
import 'win_storage.dart';

/// Windows-native extractor powered by bundled `yt-dlp.exe` (with pure-Dart
/// HTTP fallback for YouTube Community Posts), emitting the exact map schema
/// consumed by [AnalyzedVideo], [AnalyzedPlaylist], and [MediaListEntry].
class WinExtractor {
  WinExtractor._();

  static Future<Map<String, dynamic>> analyzeInput(String rawInput) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Please enter a link or search query.');
    }

    final url = _normalizeSupportedUrl(trimmed);
    if (url == null) {
      if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        throw const FormatException(
          'Only YouTube, Instagram, and Facebook links are supported.',
        );
      }
      return searchYouTube(trimmed);
    }

    // YouTube Community Posts (/post/...)
    if (_looksLikeYouTubeCommunityPost(url)) {
      return _extractYouTubeCommunityPost(url);
    }

    final ytdlp = WinStorage.findBundledExecutable('yt-dlp.exe') ?? 'yt-dlp.exe';
    final isYouTubePlaylistOrChannel = _looksLikeYouTubeCollection(url);
    final cookiePath = await WinCookieStore.getYtDlpCookiesFilePath();

    final args = <String>[
      '--no-warnings',
      '--ignore-errors',
      '--dump-single-json',
      if (cookiePath != null) ...['--cookies', cookiePath],
      if (isYouTubePlaylistOrChannel) '--flat-playlist',
      '--socket-timeout',
      '20',
      url,
    ];

    final res = await Process.run(ytdlp, args);
    final stdoutStr = '${res.stdout}'.trim();
    if (stdoutStr.isEmpty) {
      final errStr = '${res.stderr}'.trim();
      throw StateError(
        errStr.isNotEmpty
            ? _cleanYtDlpError(errStr)
            : 'Could not extract streams for this link.',
      );
    }

    final jsonMap = jsonDecode(stdoutStr);
    if (jsonMap is! Map<String, dynamic>) {
      throw StateError('Unexpected metadata response from extractor.');
    }

    final type = '${jsonMap['_type'] ?? ''}';
    if (type == 'playlist' && jsonMap['entries'] is List) {
      final entries = (jsonMap['entries'] as List)
          .whereType<Map<String, dynamic>>()
          .toList();
      final extractorKey = '${jsonMap['extractor_key'] ?? ''}'.toLowerCase();
      if (extractorKey.contains('youtube')) {
        return _buildPlaylistMap(jsonMap, entries, url);
      }
      return _buildSocialCarouselMap(jsonMap, entries, url);
    }

    return _buildSingleVideoOrPhotoMap(jsonMap, url);
  }

  static Future<Map<String, dynamic>> searchYouTube(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return {'kind': 'search', 'query': '', 'results': const <dynamic>[]};
    }

    final ytdlp = WinStorage.findBundledExecutable('yt-dlp.exe') ?? 'yt-dlp.exe';
    final cookiePath = await WinCookieStore.getYtDlpCookiesFilePath();
    final res = await Process.run(ytdlp, [
      '--no-warnings',
      '--flat-playlist',
      '--dump-single-json',
      if (cookiePath != null) ...['--cookies', cookiePath],
      'ytsearch15:$trimmed',
    ]);
    final out = '${res.stdout}'.trim();
    if (out.isEmpty) {
      throw StateError('YouTube search returned no results.');
    }
    return _parseFlatListResponse(out, query: trimmed);
  }

  static Future<Map<String, dynamic>> getTrendingVideos() async {
    final ytdlp = WinStorage.findBundledExecutable('yt-dlp.exe') ?? 'yt-dlp.exe';
    final cookiePath = await WinCookieStore.getYtDlpCookiesFilePath();
    final res = await Process.run(ytdlp, [
      '--no-warnings',
      '--flat-playlist',
      '--playlist-end',
      '20',
      '--dump-single-json',
      if (cookiePath != null) ...['--cookies', cookiePath],
      'https://www.youtube.com/feed/trending',
    ]);
    final out = '${res.stdout}'.trim();
    if (out.isNotEmpty) {
      final parsed = _parseFlatListResponse(out, query: 'Trending Now');
      if ((parsed['results'] as List).isNotEmpty) {
        return parsed;
      }
    }
    return searchYouTube('Trending music videos');
  }

  static Future<Map<String, dynamic>> getKioskFeed(
    String kioskIdRaw, {
    String? region,
  }) async {
    final id = kioskIdRaw.trim().toLowerCase();
    final geoCode = (region != null && region.trim().length == 2)
        ? region.trim().toUpperCase()
        : null;
    final (title, feedUrl, fallbackQuery) = switch (id) {
      'gaming' => (
          'Gaming trends',
          'https://www.youtube.com/gaming/trending',
          'Gaming trending videos',
        ),
      'music' => (
          'Trending music',
          'https://www.youtube.com/feed/trending?bp=4gINGgt5dG1hX2NoYXJ0cw%3D%3D',
          'Trending music hits',
        ),
      'movies' => (
          'Trending movies & shows',
          'https://www.youtube.com/feed/trending?bp=4gIKGgh0cmFpbGVycw%3D%3D',
          'Official movie trailer 2026',
        ),
      'podcasts' => (
          'Trending podcasts',
          'https://www.youtube.com/podcasts',
          'Popular podcasts episode',
        ),
      'live' => (
          'Live',
          'https://www.youtube.com/live',
          'Live stream today',
        ),
      _ => (
          'Trending',
          'https://www.youtube.com/feed/trending',
          'Trending videos',
        ),
    };

    try {
      final ytdlp =
          WinStorage.findBundledExecutable('yt-dlp.exe') ?? 'yt-dlp.exe';
      final cookiePath = await WinCookieStore.getYtDlpCookiesFilePath();
      final res = await Process.run(ytdlp, [
        '--no-warnings',
        '--flat-playlist',
        '--playlist-end',
        '24',
        '--dump-single-json',
        if (geoCode != null) ...[
          '--geo-bypass-country',
          geoCode,
        ],
        if (cookiePath != null) ...['--cookies', cookiePath],
        feedUrl,
      ]);
      final out = '${res.stdout}'.trim();
      if (out.isNotEmpty) {
        final parsed = _parseFlatListResponse(out, query: title);
        if ((parsed['results'] as List).isNotEmpty) {
          return {...parsed, 'kioskId': id};
        }
      }
    } catch (_) {}

    final fallback = await searchYouTube(fallbackQuery);
    return {...fallback, 'kioskId': id, 'query': title};
  }

  static Map<String, dynamic> _parseFlatListResponse(
    String jsonStdout, {
    required String query,
  }) {
    final data = jsonDecode(jsonStdout) as Map<String, dynamic>;
    final rawEntries = (data['entries'] as List?) ?? const [];
    final results = rawEntries.whereType<Map<String, dynamic>>().map((e) {
      final id = '${e['id'] ?? ''}';
      final itemUrl = '${e['webpage_url'] ?? e['url'] ?? ''}'.isNotEmpty
          ? '${e['webpage_url'] ?? e['url']}'
          : (id.isNotEmpty ? 'https://www.youtube.com/watch?v=$id' : '');
      return {
        'itemType': 'video',
        'title': '${e['title'] ?? 'YouTube Video'}',
        'url': itemUrl,
        'uploader': '${e['channel'] ?? e['uploader'] ?? 'YouTube'}',
        'durationSeconds': (e['duration'] as num?)?.toInt() ?? 0,
        'thumbnailUrl': _pickThumbnail(e, id),
        'viewCount': (e['view_count'] as num?)?.toInt() ?? 0,
      };
    }).where((m) => '${m['url']}'.isNotEmpty).toList();

    return {
      'kind': 'search',
      'query': query,
      'results': results,
    };
  }

  static String? _normalizeSupportedUrl(String raw) {
    var s = raw.trim();
    if (RegExp(
      r'^(www\.|m\.|music\.)?(youtube\.com|youtu\.be|instagram\.com|instagr\.am|facebook\.com|fb\.watch|fb\.com)/',
      caseSensitive: false,
    ).hasMatch(s)) {
      s = 'https://$s';
    }
    final uri = Uri.tryParse(s);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return null;
    }
    final host = uri.host.toLowerCase();
    final isYt = host.endsWith('youtube.com') || host == 'youtu.be';
    final isSocial = host.endsWith('instagram.com') ||
        host.endsWith('instagr.am') ||
        host.endsWith('facebook.com') ||
        host.endsWith('fb.watch') ||
        host.endsWith('fb.com');
    if (!isYt && !isSocial) return null;
    return uri.toString();
  }

  static bool _looksLikeYouTubeCommunityPost(String url) =>
      RegExp(r'youtube\.com/(post/|channel/[^/]+/community)', caseSensitive: false)
          .hasMatch(url);

  static bool _looksLikeYouTubeCollection(String url) =>
      RegExp(
        r'youtube\.com/(playlist\?|channel/|c/|@)|[?&]list=',
        caseSensitive: false,
      ).hasMatch(url) &&
      !url.contains('/watch?v=');

  static Map<String, dynamic> _buildPlaylistMap(
    Map<String, dynamic> root,
    List<Map<String, dynamic>> entries,
    String sourceUrl,
  ) {
    final videos = <Map<String, dynamic>>[];
    final shorts = <Map<String, dynamic>>[];

    for (final e in entries) {
      final id = '${e['id'] ?? ''}';
      final rawUrl = '${e['webpage_url'] ?? e['url'] ?? ''}';
      final itemUrl = rawUrl.startsWith('http')
          ? rawUrl
          : (id.isNotEmpty ? 'https://www.youtube.com/watch?v=$id' : '');
      if (itemUrl.isEmpty) continue;
      final itemMap = {
        'itemType': 'video',
        'title': '${e['title'] ?? 'Video'}',
        'url': itemUrl,
        'uploader': '${e['channel'] ?? e['uploader'] ?? root['uploader'] ?? 'YouTube'}',
        'durationSeconds': (e['duration'] as num?)?.toInt() ?? 0,
        'thumbnailUrl': _pickThumbnail(e, id),
        'viewCount': (e['view_count'] as num?)?.toInt() ?? 0,
      };
      if (itemUrl.contains('/shorts/')) {
        shorts.add(itemMap);
      } else {
        videos.add(itemMap);
      }
    }

    final isChannel = sourceUrl.contains('/@') ||
        sourceUrl.contains('/channel/') ||
        sourceUrl.contains('/c/');

    return {
      'kind': 'playlist',
      'collectionType': isChannel ? 'channel' : 'playlist',
      'title': '${root['title'] ?? 'YouTube Collection'}',
      'url': '${root['webpage_url'] ?? sourceUrl}',
      'uploader': '${root['uploader'] ?? root['channel'] ?? 'YouTube'}',
      'thumbnailUrl': _pickThumbnail(root, ''),
      'streamCount': videos.length + shorts.length,
      'items': videos,
      'shortsItems': shorts,
    };
  }

  static Map<String, dynamic> _buildSocialCarouselMap(
    Map<String, dynamic> root,
    List<Map<String, dynamic>> entries,
    String sourceUrl,
  ) {
    final platform = sourceUrl.toLowerCase().contains('instagram') ||
            sourceUrl.toLowerCase().contains('instagr.am')
        ? 'instagram'
        : 'facebook';
    final postItems = <Map<String, dynamic>>[];
    for (int i = 0; i < entries.length; i++) {
      final e = entries[i];
      final directUrl = '${e['url'] ?? ''}';
      final thumb = _pickThumbnail(e, '');
      final isVid = ('${e['vcodec'] ?? 'none'}' != 'none') ||
          '${e['ext'] ?? ''}'.toLowerCase() == 'mp4';
      postItems.add({
        'index': i,
        'mediaKind': isVid ? 'video' : 'image',
        'format': isVid ? 'MP4' : 'JPG',
        'qualityLabel': isVid ? '${(e['height'] as num?)?.toInt() ?? 720}p' : 'HD',
        'resolution': (e['height'] as num?)?.toInt() ?? 0,
        'url': directUrl.isNotEmpty ? directUrl : thumb,
        'audioUrl': '',
        'thumbnailUrl': thumb.isNotEmpty ? thumb : directUrl,
        'needsMuxing': false,
      });
    }

    return {
      'kind': 'video',
      'id': '${root['id'] ?? sourceUrl.hashCode}',
      'platform': platform,
      'mediaSubType': postItems.length > 1 ? 'carousel' : 'photo',
      'title': '${root['title'] ?? '$platform Post'}',
      'url': sourceUrl,
      'uploader': '${root['uploader'] ?? '@creator'}',
      'durationSeconds': 0,
      'thumbnailUrl': _pickThumbnail(root, ''),
      'viewCount': 0,
      'videoOptions': const <dynamic>[],
      'audioOptions': const <dynamic>[],
      'audioTracks': const <dynamic>[],
      'postItems': postItems,
    };
  }

  static Map<String, dynamic> _buildSingleVideoOrPhotoMap(
    Map<String, dynamic> info,
    String sourceUrl,
  ) {
    final lowerUrl = sourceUrl.toLowerCase();
    final platform = lowerUrl.contains('instagram') || lowerUrl.contains('instagr.am')
        ? 'instagram'
        : (lowerUrl.contains('facebook') || lowerUrl.contains('fb.')
            ? 'facebook'
            : 'youtube');

    final id = '${info['id'] ?? sourceUrl.hashCode}';
    final duration = (info['duration'] as num?)?.toInt() ?? 0;
    final thumbUrl = _pickThumbnail(info, platform == 'youtube' ? id : '');
    final formats = ((info['formats'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();

    final videoFormats = formats.where((f) {
      final vcodec = '${f['vcodec'] ?? 'none'}';
      final proto = '${f['protocol'] ?? 'https'}';
      final url = '${f['url'] ?? ''}';
      return vcodec != 'none' &&
          url.startsWith('http') &&
          !proto.contains('m3u8_native') &&
          (f['height'] as num?) != null &&
          (f['height'] as num).toInt() > 0;
    }).toList();

    final audioFormats = formats.where((f) {
      final vcodec = '${f['vcodec'] ?? 'none'}';
      final acodec = '${f['acodec'] ?? 'none'}';
      final url = '${f['url'] ?? ''}';
      return vcodec == 'none' && acodec != 'none' && url.startsWith('http');
    }).toList();

    final bestM4a = _pickBestAudio(audioFormats, preferExt: 'm4a');
    final bestOpus = _pickBestAudio(audioFormats, preferExt: 'webm');
    final bestAnyAudio = bestM4a ?? bestOpus ?? (audioFormats.isNotEmpty ? audioFormats.last : null);

    // Group video options by resolution + format
    final byKey = <String, Map<String, dynamic>>{};
    for (final f in videoFormats) {
      final h = (f['height'] as num).toInt();
      final ext = '${f['ext'] ?? 'mp4'}'.toLowerCase();
      final fmtName = ext == 'webm' ? 'WebM' : 'MP4';
      final key = '${h}_$fmtName';
      final isVideoOnly = '${f['acodec'] ?? 'none'}' == 'none';
      if (isVideoOnly && bestAnyAudio == null) continue;

      final existing = byKey[key];
      final curTbr = (f['tbr'] as num?)?.toDouble() ?? 0;
      final prevTbr = (existing?['_tbr'] as num?)?.toDouble() ?? -1;
      if (existing != null && curTbr <= prevTbr) continue;

      final pairedAudio = isVideoOnly
          ? (fmtName == 'WebM' ? (bestOpus ?? bestAnyAudio) : (bestM4a ?? bestAnyAudio))
          : null;
      final vBytes = _estimateBytes(f, duration);
      final aBytes = pairedAudio != null ? _estimateBytes(pairedAudio, duration) : 0;

      byKey[key] = {
        'resolution': h,
        'qualityLabel': h >= 2160 ? '4K (2160p)' : '${h}p',
        'format': fmtName,
        'codec': '${f['vcodec'] ?? 'avc1'}',
        'fps': (f['fps'] as num?)?.toInt() ?? 30,
        'bitrateBps': ((curTbr) * 1000).toInt(),
        'estimatedBytes': vBytes + aBytes,
        'isEstimatedSize': (f['filesize'] ?? f['filesize_approx']) == null,
        'needsMuxing': isVideoOnly,
        'videoUrl': '${f['url'] ?? ''}',
        'audioUrl': '${pairedAudio?['url'] ?? ''}',
        'videoItag': int.tryParse('${f['format_id'] ?? ''}') ?? -1,
        'audioItag': int.tryParse('${pairedAudio?['format_id'] ?? ''}') ?? -1,
        '_tbr': curTbr,
      };
    }

    final videoOptions = byKey.values
        .map((m) => Map<String, dynamic>.from(m)..remove('_tbr'))
        .toList()
      ..sort((a, b) {
        final cmp = (b['resolution'] as int).compareTo(a['resolution'] as int);
        if (cmp != 0) return cmp;
        return a['format'] == 'MP4' ? -1 : 1;
      });

    // If no segmented HTTP video formats found, check single fallback url
    if (videoOptions.isEmpty && '${info['url'] ?? ''}'.startsWith('http')) {
      final isImg = duration == 0 &&
          RegExp(r'\.(jpg|jpeg|png|webp)', caseSensitive: false)
              .hasMatch('${info['url']}');
      if (isImg) {
        return {
          'kind': 'video',
          'id': id,
          'platform': platform,
          'mediaSubType': 'photo',
          'title': '${info['title'] ?? 'Photo'}',
          'url': sourceUrl,
          'uploader': '${info['uploader'] ?? 'Creator'}',
          'durationSeconds': 0,
          'thumbnailUrl': thumbUrl.isNotEmpty ? thumbUrl : '${info['url']}',
          'viewCount': 0,
          'videoOptions': const <dynamic>[],
          'audioOptions': const <dynamic>[],
          'audioTracks': const <dynamic>[],
          'postItems': [
            {
              'index': 0,
              'mediaKind': 'image',
              'format': 'JPG',
              'qualityLabel': 'HD',
              'resolution': 0,
              'url': '${info['url']}',
              'audioUrl': '',
              'thumbnailUrl': thumbUrl.isNotEmpty ? thumbUrl : '${info['url']}',
              'needsMuxing': false,
            },
          ],
        };
      }
      final h = (info['height'] as num?)?.toInt() ?? 720;
      videoOptions.add({
        'resolution': h,
        'qualityLabel': '${h}p',
        'format': 'MP4',
        'codec': '${info['vcodec'] ?? 'h264'}',
        'fps': 30,
        'bitrateBps': 0,
        'estimatedBytes': (info['filesize'] as num?)?.toInt() ?? 0,
        'isEstimatedSize': true,
        'needsMuxing': false,
        'videoUrl': '${info['url']}',
        'audioUrl': '',
        'videoItag': -1,
        'audioItag': -1,
      });
    }

    // Audio options (MP3 64..320 + M4A + OPUS)
    final audioOptions = <Map<String, dynamic>>[];
    if (bestAnyAudio != null || videoOptions.isNotEmpty) {
      final srcUrl = '${bestAnyAudio?['url'] ?? videoOptions.first['videoUrl'] ?? ''}';
      if (srcUrl.isNotEmpty) {
        for (final kbps in [64, 128, 192, 256, 320]) {
          final estBytes = duration > 0 ? (kbps * 1000 ~/ 8) * duration : 0;
          audioOptions.add({
            'format': 'MP3',
            'bitrateKbps': kbps,
            'qualityLabel': '$kbps kbps',
            'codec': 'mp3',
            'estimatedBytes': estBytes,
            'isEstimatedSize': true,
            'needsTranscode': true,
            'audioUrl': srcUrl,
            'audioItag': int.tryParse('${bestAnyAudio?['format_id'] ?? ''}') ?? -1,
            'sourceMime': 'audio/mp4',
          });
        }
      }
      if (bestM4a != null) {
        final kbps = ((bestM4a['abr'] as num?)?.toInt() ?? 128).clamp(32, 512);
        audioOptions.add({
          'format': 'M4A',
          'bitrateKbps': kbps,
          'qualityLabel': '$kbps kbps',
          'codec': '${bestM4a['acodec'] ?? 'aac'}',
          'estimatedBytes': _estimateBytes(bestM4a, duration),
          'isEstimatedSize': bestM4a['filesize'] == null,
          'needsTranscode': false,
          'audioUrl': '${bestM4a['url']}',
          'audioItag': int.tryParse('${bestM4a['format_id'] ?? ''}') ?? -1,
          'sourceMime': 'audio/mp4',
        });
      }
      if (bestOpus != null) {
        final kbps = ((bestOpus['abr'] as num?)?.toInt() ?? 160).clamp(32, 512);
        audioOptions.add({
          'format': 'OPUS',
          'bitrateKbps': kbps,
          'qualityLabel': '$kbps kbps',
          'codec': '${bestOpus['acodec'] ?? 'opus'}',
          'estimatedBytes': _estimateBytes(bestOpus, duration),
          'isEstimatedSize': bestOpus['filesize'] == null,
          'needsTranscode': false,
          'audioUrl': '${bestOpus['url']}',
          'audioItag': int.tryParse('${bestOpus['format_id'] ?? ''}') ?? -1,
          'sourceMime': 'audio/webm',
        });
      }
    }

    // Audio tracks grouping by language
    final audioTracks = _buildAudioTracks(audioFormats, duration);

    // Best combined audio+video HTTPS stream for instant online playback
    final progressiveMatches = videoFormats.where((f) {
      final ac = '${f['acodec'] ?? 'none'}';
      final url = '${f['url'] ?? ''}';
      return ac != 'none' && url.startsWith('https://');
    }).toList()
      ..sort((a, b) =>
          ((b['height'] as num?)?.toInt() ?? 0).compareTo((a['height'] as num?)?.toInt() ?? 0));
    final progressiveUrl = progressiveMatches.isNotEmpty
        ? '${progressiveMatches.first['url']}'
        : (videoOptions.isNotEmpty ? '${videoOptions.first['videoUrl'] ?? ''}' : '');

    final rawDesc = '${info['description'] ?? ''}'.trim();
    final cleanDesc = rawDesc.length > 4000 ? rawDesc.substring(0, 4000) : rawDesc;

    return {
      'kind': 'video',
      'id': id,
      'platform': platform,
      'mediaSubType': lowerUrl.contains('/reel/') ? 'reel' : 'video',
      'title': '${info['title'] ?? 'YT Flow Media'}',
      'url': '${info['webpage_url'] ?? sourceUrl}',
      'uploader': '${info['uploader'] ?? info['channel'] ?? 'Unknown'}',
      'durationSeconds': duration,
      'thumbnailUrl': thumbUrl,
      'viewCount': (info['view_count'] as num?)?.toInt() ?? 0,
      'streamUrl': progressiveUrl,
      'description': cleanDesc,
      'relatedVideos': const <dynamic>[],
      'videoOptions': videoOptions,
      'audioOptions': audioOptions,
      'audioTracks': audioTracks,
      'postItems': const <dynamic>[],
    };
  }

  static List<Map<String, dynamic>> _buildAudioTracks(
    List<Map<String, dynamic>> audioFormats,
    int duration,
  ) {
    if (audioFormats.isEmpty) return const [];
    final byLang = <String, List<Map<String, dynamic>>>{};
    for (final f in audioFormats) {
      final lang = '${f['language'] ?? 'default'}'.trim().toLowerCase();
      byLang.putIfAbsent(lang.isEmpty ? 'default' : lang, () => []).add(f);
    }
    if (byLang.length <= 1) return const [];

    return byLang.entries.map((entry) {
      final m4a = _pickBestAudio(entry.value, preferExt: 'm4a');
      final opus = _pickBestAudio(entry.value, preferExt: 'webm');
      final best = m4a ?? opus ?? entry.value.first;
      final note = '${best['format_note'] ?? entry.key}';
      final isOrig = note.toLowerCase().contains('original') ||
          entry.key == 'default';
      return {
        'trackKey': entry.key,
        'trackId': '${best['format_id'] ?? entry.key}',
        'label': note,
        'languageCode': entry.key,
        'isOriginal': isOrig,
        'isAutoDubbed': note.toLowerCase().contains('auto'),
        'm4aAudioUrl': '${m4a?['url'] ?? best['url'] ?? ''}',
        'm4aAudioItag': int.tryParse('${m4a?['format_id'] ?? ''}') ?? -1,
        'm4aBytes': m4a != null ? _estimateBytes(m4a, duration) : 0,
        'opusAudioUrl': '${opus?['url'] ?? best['url'] ?? ''}',
        'opusAudioItag': int.tryParse('${opus?['format_id'] ?? ''}') ?? -1,
        'opusBytes': opus != null ? _estimateBytes(opus, duration) : 0,
        'bestAudioUrl': '${best['url'] ?? ''}',
        'bestAudioItag': int.tryParse('${best['format_id'] ?? ''}') ?? -1,
        'bestBytes': _estimateBytes(best, duration),
      };
    }).toList();
  }

  static Map<String, dynamic>? _pickBestAudio(
    List<Map<String, dynamic>> list, {
    required String preferExt,
  }) {
    final matching = list
        .where((f) => '${f['ext'] ?? ''}'.toLowerCase() == preferExt)
        .toList();
    if (matching.isEmpty) return null;
    matching.sort(
      (a, b) => ((b['abr'] as num?) ?? (b['tbr'] as num?) ?? 0)
          .compareTo((a['abr'] as num?) ?? (a['tbr'] as num?) ?? 0),
    );
    return matching.first;
  }

  static int _estimateBytes(Map<String, dynamic> fmt, int durationSec) {
    final exact = (fmt['filesize'] as num?)?.toInt() ??
        (fmt['filesize_approx'] as num?)?.toInt();
    if (exact != null && exact > 0) return exact;
    final tbr = (fmt['tbr'] as num?)?.toDouble() ??
        (fmt['abr'] as num?)?.toDouble() ??
        0;
    if (tbr > 0 && durationSec > 0) {
      return ((tbr * 1000 / 8) * durationSec).toInt();
    }
    return 0;
  }

  static String _pickThumbnail(Map<String, dynamic> obj, String videoId) {
    final direct = '${obj['thumbnail'] ?? ''}'.trim();
    if (direct.isNotEmpty) return direct;
    final list = obj['thumbnails'];
    if (list is List && list.isNotEmpty) {
      final last = list.last;
      if (last is Map && '${last['url'] ?? ''}'.isNotEmpty) {
        return '${last['url']}';
      }
    }
    if (videoId.isNotEmpty) {
      return 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
    }
    return '';
  }

  static Future<Map<String, dynamic>> _extractYouTubeCommunityPost(
    String postUrl,
  ) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(postUrl));
      req.headers.set(
        'User-Agent',
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/134.0.0.0 Safari/537.36',
      );
      final resp = await req.close();
      final html = await utf8.decodeStream(resp);
      final imgMatches = RegExp(
        r'https://yt3\.ggpht\.com/[^"\\\s<>]+',
      ).allMatches(html);
      final uniqueImgs = imgMatches
          .map((m) => m.group(0)!)
          .where((u) => !u.contains('=s48') && !u.contains('=s68'))
          .toSet()
          .toList();
      if (uniqueImgs.isEmpty) {
        throw StateError('No images found in YouTube Community Post.');
      }
      final postItems = List.generate(uniqueImgs.length, (i) {
        return {
          'index': i,
          'mediaKind': 'image',
          'format': 'JPG',
          'qualityLabel': 'HD',
          'resolution': 0,
          'url': uniqueImgs[i],
          'audioUrl': '',
          'thumbnailUrl': uniqueImgs[i],
          'needsMuxing': false,
        };
      });
      return {
        'kind': 'video',
        'id': postUrl.hashCode.toString(),
        'platform': 'youtube',
        'mediaSubType': postItems.length > 1 ? 'carousel' : 'photo',
        'title': 'YouTube Community Post',
        'url': postUrl,
        'uploader': 'YouTube',
        'durationSeconds': 0,
        'thumbnailUrl': uniqueImgs.first,
        'viewCount': 0,
        'videoOptions': const <dynamic>[],
        'audioOptions': const <dynamic>[],
        'audioTracks': const <dynamic>[],
        'postItems': postItems,
      };
    } finally {
      client.close(force: true);
    }
  }

  static String _cleanYtDlpError(String raw) {
    final lines = raw
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.startsWith('ERROR:'))
        .toList();
    if (lines.isNotEmpty) {
      return lines.last.replaceFirst('ERROR:', '').trim();
    }
    return raw.split('\n').last.trim();
  }
}
