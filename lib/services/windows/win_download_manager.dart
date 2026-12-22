import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'win_cookie_store.dart';
import 'win_extractor.dart';
import 'win_storage.dart';

/// Windows-native segmented HTTP + FFmpeg/yt-dlp download manager matching
/// Android `NativeBridge.downloadEvents()` payloads.
class WinDownloadManager {
  WinDownloadManager._();
  static final WinDownloadManager instance = WinDownloadManager._();

  final StreamController<Map<dynamic, dynamic>> _events =
      StreamController<Map<dynamic, dynamic>>.broadcast();

  Stream<Map<dynamic, dynamic>> get events => _events.stream;

  int _maxConcurrent = 3; // 0 = unlimited
  final List<_DownloadJob> _queue = [];
  final Map<String, _DownloadJob> _active = {};
  final Set<String> _pausedIds = {};
  final Set<String> _cancelledIds = {};
  final Map<String, HttpClient> _activeClients = {};
  final Map<String, Process> _activeProcesses = {};

  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  void updatePrefs(Map<String, dynamic> prefs) {
    final limit = (prefs['maxConcurrentDownloads'] as num?)?.toInt();
    if (limit != null) {
      _maxConcurrent = limit == 0 ? 0 : limit.clamp(1, 12);
      _pumpQueue();
    }
  }

  Future<void> enqueue(Map<String, dynamic> payload, {bool isResume = false}) async {
    final id = '${payload['id'] ?? ''}';
    if (id.isEmpty) return;

    final maxLimit = (payload['maxConcurrentDownloads'] as num?)?.toInt();
    if (maxLimit != null) {
      _maxConcurrent = maxLimit == 0 ? 0 : maxLimit.clamp(1, 12);
    }

    _pausedIds.remove(id);
    _cancelledIds.remove(id);
    _queue.removeWhere((j) => j.id == id);

    if (_active.containsKey(id)) return;

    final job = _DownloadJob(id: id, payload: Map<String, dynamic>.from(payload), isResume: isResume);
    _queue.add(job);
    _emit(
      id: id,
      status: 'queued',
      progress: 0.0,
      phaseText: isResume ? 'Resuming...' : 'Queued...',
    );
    _pumpQueue();
  }

  Future<void> pause(String id) async {
    _pausedIds.add(id);
    _queue.removeWhere((j) => j.id == id);

    final client = _activeClients.remove(id);
    client?.close(force: true);

    final proc = _activeProcesses.remove(id);
    if (proc != null) {
      proc.kill(ProcessSignal.sigkill);
    }

    _emit(
      id: id,
      status: 'paused',
      speedBps: 0,
      phaseText: 'Paused (tap Resume)',
    );
  }

  Future<void> cancel(String id) async {
    _cancelledIds.add(id);
    _pausedIds.remove(id);
    _queue.removeWhere((j) => j.id == id);

    final client = _activeClients.remove(id);
    client?.close(force: true);

    final proc = _activeProcesses.remove(id);
    if (proc != null) {
      proc.kill(ProcessSignal.sigkill);
    }

    await _cleanupPartFiles(id);
    _emit(
      id: id,
      status: 'cancelled',
      speedBps: 0,
      phaseText: 'Cancelled',
    );
  }

  void _pumpQueue() {
    while (_queue.isNotEmpty &&
        (_maxConcurrent == 0 || _active.length < _maxConcurrent)) {
      final job = _queue.removeAt(0);
      if (_cancelledIds.contains(job.id) || _pausedIds.contains(job.id)) {
        continue;
      }
      _active[job.id] = job;
      unawaited(_runJob(job));
    }
  }

  Future<void> _runJob(_DownloadJob job) async {
    final id = job.id;
    final payload = job.payload;
    try {
      var title = '${payload['title'] ?? 'YT Flow Media'}'.trim();
      if (title.isEmpty) title = 'YT Flow Media';
      final uploader = '${payload['uploader'] ?? 'YT Flow'}';
      final pageUrl = '${payload['pageUrl'] ?? ''}'.trim();
      final mediaKind = '${payload['mediaKind'] ?? 'video'}'.toLowerCase();
      final format = '${payload['format'] ?? 'MP4'}'.toUpperCase();
      final resolution = (payload['resolution'] as num?)?.toInt() ?? 720;
      final bitrateKbps = (payload['bitrateKbps'] as num?)?.toInt() ?? 192;
      final needsMuxing = payload['needsMuxing'] == true;
      final locationMode = '${payload['locationMode'] ?? 'downloads'}';
      final isPrivate = payload['isPrivate'] == true || locationMode == 'private_vault';
      final thumbnailUrl = '${payload['thumbnailUrl'] ?? ''}';

      var videoUrl = '${payload['videoUrl'] ?? ''}'.trim();
      var audioUrl = '${payload['audioUrl'] ?? ''}'.trim();

      // Refresh expired URLs or resolve flat playlist entries automatically.
      if ((mediaKind == 'video' && videoUrl.isEmpty) ||
          (mediaKind == 'audio' && audioUrl.isEmpty) ||
          (mediaKind == 'image' && videoUrl.isEmpty)) {
        if (pageUrl.isEmpty) {
          throw StateError('Missing source URL for download.');
        }
        _emit(id: id, status: 'downloading', phaseText: 'Fetching stream links...');
        final fresh = await _resolveFreshUrls(
          pageUrl: pageUrl,
          mediaKind: mediaKind,
          resolution: resolution,
          format: format,
          bitrateKbps: bitrateKbps,
        );
        if (fresh != null) {
          videoUrl = fresh.videoUrl;
          audioUrl = fresh.audioUrl;
        }
      }

      if (_isCancelledOrPaused(id)) return;

      final partsDir = await WinStorage.getPartsDir();
      final extLower = _outputExtension(mediaKind, format);
      final isHlsOrSpecial =
          videoUrl.contains('.m3u8') || audioUrl.contains('.m3u8');

      File? producedTempFile;

      if (!isHlsOrSpecial &&
          ((mediaKind == 'image' && videoUrl.isNotEmpty) ||
              (mediaKind == 'audio' && audioUrl.isNotEmpty) ||
              (mediaKind == 'video' && videoUrl.isNotEmpty))) {
        try {
          producedTempFile = await _runSegmentedAndProcess(
            job: job,
            partsDir: partsDir,
            mediaKind: mediaKind,
            format: format,
            extLower: extLower,
            title: title,
            uploader: uploader,
            thumbnailUrl: thumbnailUrl,
            videoUrl: videoUrl,
            audioUrl: audioUrl,
            needsMuxing: needsMuxing || (audioUrl.isNotEmpty && videoUrl.isNotEmpty),
            bitrateKbps: bitrateKbps,
          );
        } on _UserStoppedException {
          return;
        } catch (e) {
          if (_isCancelledOrPaused(id)) return;
          // If CDN link expired (403) or had protocol issues, fallback to yt-dlp.
          if (pageUrl.isEmpty) rethrow;
          producedTempFile = await _runYtDlpFallback(
            id: id,
            partsDir: partsDir,
            pageUrl: pageUrl,
            mediaKind: mediaKind,
            format: format,
            extLower: extLower,
            resolution: resolution,
            bitrateKbps: bitrateKbps,
            title: title,
            uploader: uploader,
          );
        }
      } else {
        if (pageUrl.isEmpty) {
          throw StateError('No downloadable stream available.');
        }
        producedTempFile = await _runYtDlpFallback(
          id: id,
          partsDir: partsDir,
          pageUrl: pageUrl,
          mediaKind: mediaKind,
          format: format,
          extLower: extLower,
          resolution: resolution,
          bitrateKbps: bitrateKbps,
          title: title,
          uploader: uploader,
        );
      }

      if (_isCancelledOrPaused(id)) return;
      if (!await producedTempFile.exists()) {
        throw StateError('Download did not produce an output file.');
      }

      final finalFile = await WinStorage.saveCompletedFile(
        sourceFile: producedTempFile,
        title: title,
        extension: extLower,
        mediaKind: mediaKind,
        locationMode: isPrivate ? 'private_vault' : locationMode,
      );
      final finalSize = await finalFile.length();
      await _cleanupPartFiles(id);

      _emit(
        id: id,
        status: 'completed',
        progress: 1.0,
        downloadedBytes: finalSize,
        totalBytes: finalSize,
        speedBps: 0,
        phaseText: isPrivate ? 'Saved to Private Folder' : 'Completed',
        savedUri: finalFile.path,
        displayPath: isPrivate ? 'Private Folder' : finalFile.path,
        mimeType: _mimeTypeFor(mediaKind, extLower),
      );
    } on _UserStoppedException {
      // Handled via pause()/cancel().
    } catch (e) {
      if (!_isCancelledOrPaused(id)) {
        _emit(
          id: id,
          status: 'failed',
          speedBps: 0,
          phaseText: 'Failed',
          errorMessage: e.toString().replaceFirst('Bad state: ', ''),
        );
      }
    } finally {
      _active.remove(id);
      _activeClients.remove(id)?.close(force: true);
      _activeProcesses.remove(id);
      _pumpQueue();
    }
  }

  Future<File> _runSegmentedAndProcess({
    required _DownloadJob job,
    required Directory partsDir,
    required String mediaKind,
    required String format,
    required String extLower,
    required String title,
    required String uploader,
    required String thumbnailUrl,
    required String videoUrl,
    required String audioUrl,
    required bool needsMuxing,
    required int bitrateKbps,
  }) async {
    final id = job.id;
    final tracker = _ProgressTracker(id: id, onEmit: _emit);

    if (mediaKind == 'image') {
      final imgPart = File(p.join(partsDir.path, '$id.image.part'));
      await _downloadFileWithCheckpoints(
        id: id,
        url: videoUrl,
        target: imgPart,
        checkpointKey: 'image',
        partsDir: partsDir,
        onProgress: (done, total, speed) =>
            tracker.reportSingle('Downloading photo...', done, total, speed),
      );
      return imgPart;
    }

    if (mediaKind == 'audio') {
      final audioPart = File(p.join(partsDir.path, '$id.audio.part'));
      await _downloadFileWithCheckpoints(
        id: id,
        url: audioUrl,
        target: audioPart,
        checkpointKey: 'audio',
        partsDir: partsDir,
        onProgress: (done, total, speed) =>
            tracker.reportSingle('Downloading audio...', done, total, speed),
      );
      if (_isCancelledOrPaused(id)) throw const _UserStoppedException();

      if (format == 'MP3' || format == 'M4A' || format == 'OPUS') {
        _emit(
          id: id,
          status: 'processing',
          progress: 0.94,
          speedBps: 0,
          phaseText: format == 'MP3' ? 'Encoding MP3...' : 'Finalizing audio...',
        );
        final outFile = File(p.join(partsDir.path, '$id.final.$extLower'));
        final ffmpeg = WinStorage.findBundledExecutable('ffmpeg.exe') ?? 'ffmpeg.exe';

        File? thumbFile;
        if (format == 'MP3' && thumbnailUrl.isNotEmpty) {
          thumbFile = await _tryFetchThumbnail(partsDir, id, thumbnailUrl);
        }

        final args = <String>['-y', '-i', audioPart.path];
        if (thumbFile != null) {
          args.addAll(['-i', thumbFile.path, '-map', '0:a', '-map', '1:v', '-c:v', 'mjpeg', '-disposition:v:0', 'attached_pic', '-id3v2_version', '3']);
        } else {
          args.add('-vn');
        }
        if (format == 'MP3') {
          args.addAll(['-c:a', 'libmp3lame', '-b:a', '${bitrateKbps.clamp(64, 320)}k']);
        } else if (format == 'M4A') {
          final isLikelyAac = audioUrl.contains('itag=140') || audioUrl.contains('mime=audio%2Fmp4');
          args.addAll(['-c:a', isLikelyAac ? 'copy' : 'aac', if (!isLikelyAac) ...['-b:a', '${bitrateKbps.clamp(64, 256)}k']]);
        } else {
          args.addAll(['-c:a', 'copy']);
        }
        args.addAll([
          '-metadata',
          'title=$title',
          '-metadata',
          'artist=$uploader',
          outFile.path,
        ]);

        final res = await _runProcess(id, ffmpeg, args);
        if (res.exitCode == 0 && await outFile.exists() && await outFile.length() > 0) {
          return outFile;
        }
        // Fallback without cover/copy if strict mux fails
        if (format == 'MP3') {
          final simpleRes = await _runProcess(id, ffmpeg, [
            '-y',
            '-i',
            audioPart.path,
            '-vn',
            '-c:a',
            'libmp3lame',
            '-b:a',
            '${bitrateKbps.clamp(64, 320)}k',
            outFile.path,
          ]);
          if (simpleRes.exitCode == 0 && await outFile.exists()) {
            return outFile;
          }
        }
      }
      return audioPart;
    }

    // Video download
    final videoPart = File(p.join(partsDir.path, '$id.video.part'));
    if (!needsMuxing || audioUrl.isEmpty) {
      await _downloadFileWithCheckpoints(
        id: id,
        url: videoUrl,
        target: videoPart,
        checkpointKey: 'video',
        partsDir: partsDir,
        onProgress: (done, total, speed) =>
            tracker.reportSingle('Downloading video...', done, total, speed),
      );
      return videoPart;
    }

    final audioPart = File(p.join(partsDir.path, '$id.vaudio.part'));
    int vDone = 0, vTotal = 0, vSpeed = 0;
    int aDone = 0, aTotal = 0, aSpeed = 0;

    void emitCombined() {
      final totalDone = vDone + aDone;
      final totalSize = (vTotal > 0 && aTotal > 0) ? (vTotal + aTotal) : max(vTotal, totalDone);
      final prog = totalSize > 0 ? (totalDone / totalSize).clamp(0.0, 0.94) : 0.0;
      tracker.emitThrottle(
        status: 'downloading',
        progress: prog,
        downloadedBytes: totalDone,
        totalBytes: totalSize,
        speedBps: vSpeed + aSpeed,
        phaseText: 'Downloading video & audio...',
      );
    }

    await Future.wait([
      _downloadFileWithCheckpoints(
        id: id,
        url: videoUrl,
        target: videoPart,
        checkpointKey: 'video',
        partsDir: partsDir,
        onProgress: (d, t, s) {
          vDone = d;
          vTotal = t;
          vSpeed = s;
          emitCombined();
        },
      ),
      _downloadFileWithCheckpoints(
        id: id,
        url: audioUrl,
        target: audioPart,
        checkpointKey: 'vaudio',
        partsDir: partsDir,
        onProgress: (d, t, s) {
          aDone = d;
          aTotal = t;
          aSpeed = s;
          emitCombined();
        },
      ),
    ]);

    if (_isCancelledOrPaused(id)) throw const _UserStoppedException();

    _emit(
      id: id,
      status: 'processing',
      progress: 0.95,
      speedBps: 0,
      phaseText: 'Muxing video & audio...',
    );

    final outFile = File(p.join(partsDir.path, '$id.muxed.$extLower'));
    final ffmpeg = WinStorage.findBundledExecutable('ffmpeg.exe') ?? 'ffmpeg.exe';
    final copyArgs = <String>[
      '-y',
      '-i',
      videoPart.path,
      '-i',
      audioPart.path,
      '-c',
      'copy',
      if (extLower == 'mp4') ...['-movflags', '+faststart'],
      '-metadata',
      'title=$title',
      outFile.path,
    ];
    final res = await _runProcess(id, ffmpeg, copyArgs);
    if (res.exitCode == 0 && await outFile.exists() && await outFile.length() > 0) {
      return outFile;
    }

    // Audio codec incompatible with MP4 copy (e.g. Opus audio into MP4): transcode audio only.
    final fallbackRes = await _runProcess(id, ffmpeg, [
      '-y',
      '-i',
      videoPart.path,
      '-i',
      audioPart.path,
      '-c:v',
      'copy',
      '-c:a',
      extLower == 'webm' ? 'libopus' : 'aac',
      '-b:a',
      '192k',
      if (extLower == 'mp4') ...['-movflags', '+faststart'],
      outFile.path,
    ]);
    if (fallbackRes.exitCode == 0 && await outFile.exists() && await outFile.length() > 0) {
      return outFile;
    }

    throw StateError('FFmpeg muxing failed: ${fallbackRes.stderr}');
  }

  /// Segmented Range downloader with exact sub-chunk checkpoint persistence so
  /// Pause -> Resume picks up from the exact downloaded byte offset.
  Future<void> _downloadFileWithCheckpoints({
    required String id,
    required String url,
    required File target,
    required String checkpointKey,
    required Directory partsDir,
    required void Function(int done, int total, int speedBps) onProgress,
  }) async {
    final metaFile = File(p.join(partsDir.path, '$id.$checkpointKey.meta.json'));
    final client = _activeClients[id] ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = _userAgent;

    final probe = await _probeUrl(client, url);
    if (probe.statusCode >= 400) {
      throw HttpException('HTTP ${probe.statusCode}', uri: Uri.tryParse(url));
    }

    final totalBytes = probe.contentLength;
    final supportsRange = probe.acceptRanges && totalBytes > 0;

    // Load or initialize chunk checkpoints (4 parallel chunks for files >= 2 MiB)
    List<_ChunkState> chunks;
    if (supportsRange && totalBytes >= 2 * 1024 * 1024) {
      chunks = await _loadOrCreateChunks(metaFile, target, totalBytes, 4);
    } else if (supportsRange && await metaFile.exists() && await target.exists()) {
      chunks = await _loadOrCreateChunks(metaFile, target, totalBytes, 1);
    } else {
      chunks = [
        _ChunkState(
          index: 0,
          start: 0,
          end: totalBytes > 0 ? totalBytes - 1 : -1,
          downloaded: 0,
        ),
      ];
    }

    if (!await target.exists()) {
      await target.create(recursive: true);
    }
    final raf = await target.open(mode: FileMode.write);
    if (totalBytes > 0 && await target.length() < totalBytes && supportsRange) {
      await raf.truncate(totalBytes);
    }

    int lastSaveMs = DateTime.now().millisecondsSinceEpoch;
    int speedSampleStartMs = lastSaveMs;
    int speedSampleBytes = 0;
    int currentSpeed = 0;

    Future<void> persistMeta() async {
      final data = {
        'totalBytes': totalBytes,
        'chunks': chunks.map((c) => c.toJson()).toList(),
      };
      await metaFile.writeAsString(jsonEncode(data), flush: false);
    }

    try {
      await Future.wait(chunks.map((chunk) async {
        int chunkAttempt = 0;
        while (!chunk.isDone) {
          if (_isCancelledOrPaused(id)) {
            throw const _UserStoppedException();
          }
          chunkAttempt++;
          final offset = chunk.start + chunk.downloaded;
          try {
            final req = await client.getUrl(Uri.parse(url));
            req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
            if (supportsRange && chunk.end >= offset) {
              req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-${chunk.end}');
            } else if (supportsRange && offset > 0) {
              req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
            }

            final resp = await req.close();
            if (resp.statusCode >= 400) {
              throw HttpException('HTTP ${resp.statusCode}', uri: Uri.tryParse(url));
            }
            if (resp.statusCode == 200 && offset > 0) {
              chunk.downloaded = 0;
            }

            await for (final bytes in resp) {
              if (_isCancelledOrPaused(id)) {
                throw const _UserStoppedException();
              }
              final writePos = chunk.start + chunk.downloaded;
              await raf.setPosition(writePos);
              await raf.writeFrom(bytes);
              chunk.downloaded += bytes.length;
              speedSampleBytes += bytes.length;

              final now = DateTime.now().millisecondsSinceEpoch;
              final elapsed = now - speedSampleStartMs;
              if (elapsed >= 500) {
                currentSpeed = ((speedSampleBytes * 1000) / elapsed).round();
                speedSampleBytes = 0;
                speedSampleStartMs = now;
              }

              final totalDone = chunks.fold<int>(0, (acc, c) => acc + c.downloaded);
              onProgress(totalDone, max(totalBytes, totalDone), currentSpeed);

              if (now - lastSaveMs >= 600) {
                lastSaveMs = now;
                await persistMeta();
              }
            }
          } catch (e) {
            if (_isCancelledOrPaused(id) || e is _UserStoppedException) {
              throw const _UserStoppedException();
            }
            if (chunkAttempt >= 3) rethrow;
            await Future<void>.delayed(Duration(milliseconds: 350 * chunkAttempt));
          }
        }
      }));
    } finally {
      try {
        await persistMeta();
      } catch (_) {}
      await raf.close();
    }
  }

  Future<List<_ChunkState>> _loadOrCreateChunks(
    File metaFile,
    File target,
    int totalBytes,
    int chunkCount,
  ) async {
    if (await metaFile.exists() && await target.exists()) {
      try {
        final raw = jsonDecode(await metaFile.readAsString());
        if (raw is Map && raw['totalBytes'] == totalBytes && raw['chunks'] is List) {
          final parsed = (raw['chunks'] as List)
              .whereType<Map>()
              .map((m) => _ChunkState.fromJson(m))
              .toList();
          if (parsed.isNotEmpty) return parsed;
        }
      } catch (_) {}
    }

    final chunks = <_ChunkState>[];
    final size = (totalBytes / chunkCount).ceil();
    for (int i = 0; i < chunkCount; i++) {
      final start = i * size;
      if (start >= totalBytes) break;
      final end = min(totalBytes - 1, ((i + 1) * size) - 1);
      chunks.add(_ChunkState(index: i, start: start, end: end, downloaded: 0));
    }
    return chunks;
  }

  Future<_UrlProbe> _probeUrl(HttpClient client, String url) async {
    try {
      final req = await client.headUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final resp = await req.close();
      await resp.drain<void>();
      final len = resp.contentLength;
      final accept =
          (resp.headers.value(HttpHeaders.acceptRangesHeader) ?? '').toLowerCase() ==
              'bytes';
      if (resp.statusCode < 400 && len > 0) {
        return _UrlProbe(resp.statusCode, len, accept);
      }
    } catch (_) {}

    // Fallback Range 0-0 GET probe for CDNs that disallow HEAD
    final req = await client.getUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
    final resp = await req.close();
    await resp.drain<void>();
    final contentRange = resp.headers.value(HttpHeaders.contentRangeHeader) ?? '';
    int total = resp.contentLength;
    final match = RegExp(r'/(\d+)$').firstMatch(contentRange);
    if (match != null) {
      total = int.tryParse(match.group(1)!) ?? total;
    }
    final accept = resp.statusCode == 206 ||
        (resp.headers.value(HttpHeaders.acceptRangesHeader) ?? '').toLowerCase() ==
            'bytes';
    return _UrlProbe(resp.statusCode, total, accept);
  }

  Future<File> _runYtDlpFallback({
    required String id,
    required Directory partsDir,
    required String pageUrl,
    required String mediaKind,
    required String format,
    required String extLower,
    required int resolution,
    required int bitrateKbps,
    required String title,
    required String uploader,
  }) async {
    final ytdlp = WinStorage.findBundledExecutable('yt-dlp.exe') ?? 'yt-dlp.exe';
    final ffmpeg = WinStorage.findBundledExecutable('ffmpeg.exe') ?? 'ffmpeg.exe';
    final cookiePath = await WinCookieStore.getYtDlpCookiesFilePath();
    final outTemplate = p.join(partsDir.path, '$id.ytdlp.%(ext)s');

    final args = <String>[
      '--newline',
      '--continue',
      '--no-playlist',
      if (cookiePath != null) ...['--cookies', cookiePath],
      if (ffmpeg.contains(Platform.pathSeparator)) '--ffmpeg-location',
      if (ffmpeg.contains(Platform.pathSeparator)) File(ffmpeg).parent.path,
    ];

    if (mediaKind == 'audio') {
      args.addAll([
        '-x',
        '--audio-format',
        format.toLowerCase(),
        '--audio-quality',
        '${bitrateKbps}K',
      ]);
    } else if (mediaKind == 'video') {
      args.addAll([
        '-f',
        'bestvideo[height<=$resolution]+bestaudio/best[height<=$resolution]/best',
        '--merge-output-format',
        extLower,
      ]);
    }

    args.addAll(['-o', outTemplate, pageUrl]);

    final proc = await Process.start(ytdlp, args);
    _activeProcesses[id] = proc;

    final pctReg = RegExp(r'\[download\]\s+(\d+(?:\.\d+)?)%');
    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      final m = pctReg.firstMatch(line);
      if (m != null) {
        final pct = (double.tryParse(m.group(1)!) ?? 0.0) / 100.0;
        _emit(
          id: id,
          status: 'downloading',
          progress: pct.clamp(0.0, 0.96),
          phaseText: 'Downloading via yt-dlp (${m.group(1)}%)...',
        );
      }
    });

    final stderrBuf = StringBuffer();
    proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(stderrBuf.writeln);

    final exitCode = await proc.exitCode;
    _activeProcesses.remove(id);
    if (_isCancelledOrPaused(id)) throw const _UserStoppedException();
    if (exitCode != 0) {
      throw StateError(stderrBuf.toString().trim().isNotEmpty
          ? stderrBuf.toString().trim()
          : 'yt-dlp failed with exit code $exitCode');
    }

    // Locate produced file matching `<id>.ytdlp.*`
    final prefix = '$id.ytdlp.';
    await for (final entity in partsDir.list()) {
      if (entity is File &&
          p.basename(entity.path).startsWith(prefix) &&
          !entity.path.endsWith('.part')) {
        return entity;
      }
    }
    throw StateError('Downloaded file not found after yt-dlp finished.');
  }

  Future<_ResolvedUrls?> _resolveFreshUrls({
    required String pageUrl,
    required String mediaKind,
    required int resolution,
    required String format,
    required int bitrateKbps,
  }) async {
    final res = await WinExtractor.analyzeInput(pageUrl);
    if (res['kind'] != 'video') return null;

    if (mediaKind == 'audio') {
      final audioOpts = (res['audioOptions'] as List?)?.whereType<Map>().toList() ?? [];
      Map? chosen = audioOpts.firstWhere(
        (o) => '${o['format']}'.toUpperCase() == format,
        orElse: () => audioOpts.isNotEmpty ? audioOpts.first : <dynamic, dynamic>{},
      );
      return _ResolvedUrls('', '${chosen['audioUrl'] ?? ''}');
    }

    final videoOpts = (res['videoOptions'] as List?)?.whereType<Map>().toList() ?? [];
    Map? chosen;
    for (final v in videoOpts) {
      final r = (v['resolution'] as num?)?.toInt() ?? 0;
      if (r <= resolution && '${v['format']}'.toUpperCase() == format) {
        chosen = v;
        break;
      }
    }
    chosen ??= videoOpts.firstWhere(
      (v) => ((v['resolution'] as num?)?.toInt() ?? 0) <= resolution,
      orElse: () => videoOpts.isNotEmpty ? videoOpts.first : <dynamic, dynamic>{},
    );
    return _ResolvedUrls(
      '${chosen['videoUrl'] ?? ''}',
      '${chosen['audioUrl'] ?? ''}',
    );
  }

  Future<File?> _tryFetchThumbnail(
    Directory partsDir,
    String id,
    String thumbnailUrl,
  ) async {
    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      final req = await client.getUrl(Uri.parse(thumbnailUrl));
      final resp = await req.close();
      if (resp.statusCode >= 400) {
        client.close();
        return null;
      }
      final thumb = File(p.join(partsDir.path, '$id.thumb.jpg'));
      final sink = thumb.openWrite();
      await resp.pipe(sink);
      client.close();
      if (await thumb.length() > 0) return thumb;
    } catch (_) {}
    return null;
  }

  Future<ProcessResult> _runProcess(String id, String exe, List<String> args) async {
    final proc = await Process.start(exe, args);
    _activeProcesses[id] = proc;
    final out = StringBuffer();
    final err = StringBuffer();
    proc.stdout.transform(utf8.decoder).listen(out.write);
    proc.stderr.transform(utf8.decoder).listen(err.write);
    final code = await proc.exitCode;
    _activeProcesses.remove(id);
    if (_isCancelledOrPaused(id)) throw const _UserStoppedException();
    return ProcessResult(proc.pid, code, out.toString(), err.toString());
  }

  Future<void> _cleanupPartFiles(String id) async {
    try {
      final partsDir = await WinStorage.getPartsDir();
      await for (final entity in partsDir.list(followLinks: false)) {
        if (entity is File && p.basename(entity.path).startsWith('$id.')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  bool _isCancelledOrPaused(String id) =>
      _cancelledIds.contains(id) || _pausedIds.contains(id);

  static String _outputExtension(String mediaKind, String format) {
    final f = format.toLowerCase();
    if (f.isNotEmpty) return f;
    return switch (mediaKind) {
      'audio' => 'mp3',
      'image' => 'jpg',
      _ => 'mp4',
    };
  }

  static String _mimeTypeFor(String kind, String ext) {
    return switch (ext.toLowerCase()) {
      'mp3' => 'audio/mpeg',
      'm4a' => 'audio/mp4',
      'opus' => 'audio/webm',
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'webm' => kind == 'audio' ? 'audio/webm' : 'video/webm',
      _ => 'video/mp4',
    };
  }

  void _emit({
    required String id,
    String? status,
    double? progress,
    int? downloadedBytes,
    int? totalBytes,
    int? speedBps,
    String? phaseText,
    String? savedUri,
    String? displayPath,
    String? mimeType,
    String? errorMessage,
  }) {
    if (_events.isClosed) return;
    final map = <String, dynamic>{'id': id};
    if (status != null) map['status'] = status;
    if (progress != null) map['progress'] = progress;
    if (downloadedBytes != null) map['downloadedBytes'] = downloadedBytes;
    if (totalBytes != null) map['totalBytes'] = totalBytes;
    if (speedBps != null) map['speedBps'] = speedBps;
    if (phaseText != null) map['phaseText'] = phaseText;
    if (savedUri != null) map['savedUri'] = savedUri;
    if (displayPath != null) map['displayPath'] = displayPath;
    if (mimeType != null) map['mimeType'] = mimeType;
    if (errorMessage != null) map['errorMessage'] = errorMessage;
    _events.add(map);
  }
}

class _DownloadJob {
  final String id;
  final Map<String, dynamic> payload;
  final bool isResume;

  const _DownloadJob({
    required this.id,
    required this.payload,
    required this.isResume,
  });
}

class _ChunkState {
  final int index;
  final int start;
  final int end;
  int downloaded;

  _ChunkState({
    required this.index,
    required this.start,
    required this.end,
    required this.downloaded,
  });

  bool get isDone => end >= 0 && (start + downloaded) > end;

  Map<String, dynamic> toJson() => {
        'index': index,
        'start': start,
        'end': end,
        'downloaded': downloaded,
      };

  factory _ChunkState.fromJson(Map<dynamic, dynamic> map) => _ChunkState(
        index: (map['index'] as num).toInt(),
        start: (map['start'] as num).toInt(),
        end: (map['end'] as num).toInt(),
        downloaded: (map['downloaded'] as num).toInt(),
      );
}

class _UrlProbe {
  final int statusCode;
  final int contentLength;
  final bool acceptRanges;

  const _UrlProbe(this.statusCode, this.contentLength, this.acceptRanges);
}

class _ResolvedUrls {
  final String videoUrl;
  final String audioUrl;

  const _ResolvedUrls(this.videoUrl, this.audioUrl);
}

class _ProgressTracker {
  final String id;
  final void Function({
    required String id,
    String? status,
    double? progress,
    int? downloadedBytes,
    int? totalBytes,
    int? speedBps,
    String? phaseText,
  }) onEmit;
  int _lastEmitMs = 0;

  _ProgressTracker({required this.id, required this.onEmit});

  void reportSingle(String label, int done, int total, int speed) {
    final prog = total > 0 ? (done / total).clamp(0.0, 0.94) : 0.0;
    emitThrottle(
      status: 'downloading',
      progress: prog,
      downloadedBytes: done,
      totalBytes: total,
      speedBps: speed,
      phaseText: label,
    );
  }

  void emitThrottle({
    required String status,
    required double progress,
    required int downloadedBytes,
    required int totalBytes,
    required int speedBps,
    required String phaseText,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastEmitMs < 220) return;
    _lastEmitMs = now;
    onEmit(
      id: id,
      status: status,
      progress: progress,
      downloadedBytes: downloadedBytes,
      totalBytes: totalBytes,
      speedBps: speedBps,
      phaseText: phaseText,
    );
  }
}

class _UserStoppedException implements Exception {
  const _UserStoppedException();
}
