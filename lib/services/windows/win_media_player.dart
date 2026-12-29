import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'win_storage.dart';

typedef _OpenProcessNative = IntPtr Function(
  Uint32 dwDesiredAccess,
  Int32 bInheritHandle,
  Uint32 dwProcessId,
);
typedef _OpenProcessDart = int Function(
  int dwDesiredAccess,
  int bInheritHandle,
  int dwProcessId,
);
typedef _CloseHandleNative = Int32 Function(IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);
typedef _NtProcNative = Int32 Function(IntPtr processHandle);
typedef _NtProcDart = int Function(int processHandle);

/// Windows-native media player powered by bundled `ffplay.exe` and `ffmpeg.exe`.
/// Plays background audio invisibly (`-nodisp`) and hardware-accelerated video
/// in a synchronized FFplay window while using Win32 `NtSuspendProcess` /
/// `NtResumeProcess` for zero-flicker in-place Pause/Resume without reopening windows.
class WinMediaPlayer {
  WinMediaPlayer._();
  static final WinMediaPlayer instance = WinMediaPlayer._();

  final StreamController<Map<dynamic, dynamic>> _events =
      StreamController<Map<dynamic, dynamic>>.broadcast();

  Stream<Map<dynamic, dynamic>> get events => _events.stream;

  Process? _proc;
  Timer? _tickTimer;
  String _currentUri = '';
  bool _isVideo = false;
  bool _isPlaying = false;
  bool _isSuspended = false;
  bool _intentionalStop = false;
  double _speed = 1.0;
  double _volume = 0.8;
  String _title = 'YT Flow Media';
  int _positionMs = 0;
  int _durationMs = 0;
  int _videoWidth = 0;
  int _videoHeight = 0;
  int _lastTickEpochMs = 0;

  Future<Map<String, dynamic>> load({
    required String uri,
    required bool isVideo,
    double speed = 1.0,
    String title = 'YT Flow Media',
  }) async {
    await _stopProcess();
    _currentUri = uri;
    _isVideo = isVideo;
    _speed = speed.clamp(0.5, 2.0);
    _title = title.isEmpty ? 'YT Flow Media' : title;
    _positionMs = 0;
    _durationMs = 0;
    _videoWidth = 0;
    _videoHeight = 0;
    _isPlaying = false;

    final isRemote = uri.startsWith('https://') || uri.startsWith('http://');
    if (uri.isEmpty || (!isRemote && !File(uri).existsSync())) {
      _emitError('Media file does not exist on disk.');
      return {'ok': false};
    }

    if (!isRemote) {
      await _probeMetadata(uri);
    }

    _emitState(type: 'prepared');
    await _startProcessAt(_positionMs);
    return _snapshot();
  }

  Future<Map<String, dynamic>> play() async {
    if (_currentUri.isEmpty) return _snapshot();
    if (!_isPlaying) {
      if (_durationMs > 0 && _positionMs >= _durationMs - 300) {
        _positionMs = 0;
        await _startProcessAt(_positionMs);
        return _snapshot();
      }
      if (_proc != null && _isSuspended && _suspendOrResumeProc(_proc!, suspend: false)) {
        _isSuspended = false;
        _isPlaying = true;
        _lastTickEpochMs = DateTime.now().millisecondsSinceEpoch;
        _startTickTimer();
        _emitState(type: 'progress');
        return _snapshot();
      }
      await _startProcessAt(_positionMs);
    }
    return _snapshot();
  }

  Future<Map<String, dynamic>> pause() async {
    _updatePositionClock();
    if (_proc != null && !_isSuspended && _suspendOrResumeProc(_proc!, suspend: true)) {
      _tickTimer?.cancel();
      _tickTimer = null;
      _isSuspended = true;
      _isPlaying = false;
      _emitState(type: 'progress');
      return _snapshot();
    }
    await _stopProcess();
    _isPlaying = false;
    _emitState(type: 'progress');
    return _snapshot();
  }

  Future<Map<String, dynamic>> seek(int positionMs) async {
    final target = _durationMs > 0
        ? positionMs.clamp(0, _durationMs)
        : (positionMs < 0 ? 0 : positionMs);
    _positionMs = target;
    if (_isPlaying) {
      await _startProcessAt(_positionMs);
    } else {
      await _stopProcess();
      _emitState(type: 'progress');
    }
    return _snapshot();
  }

  Future<Map<String, dynamic>> setSpeed(double speed) async {
    _updatePositionClock();
    _speed = speed.clamp(0.5, 2.0);
    if (_isPlaying) {
      await _startProcessAt(_positionMs);
    } else {
      await _stopProcess();
      _emitState(type: 'progress');
    }
    return _snapshot();
  }

  Future<double> getVolume() async => _volume;

  Future<double> setVolume(double volume) async {
    final next = volume.clamp(0.0, 1.0);
    final changed = (next - _volume).abs() > 0.04;
    _volume = next;
    if (_isPlaying && changed) {
      _updatePositionClock();
      await _startProcessAt(_positionMs);
    }
    return _volume;
  }

  Future<void> dispose() async {
    await _stopProcess();
    _currentUri = '';
    _isPlaying = false;
    _positionMs = 0;
    _durationMs = 0;
    if (!_events.isClosed) {
      _events.add({'type': 'disposed'});
    }
  }

  Future<Uint8List?> getArtwork(String uri) async {
    if (uri.isEmpty ||
        uri.startsWith('http://') ||
        uri.startsWith('https://') ||
        !File(uri).existsSync()) {
      return null;
    }
    try {
      final ffmpeg = WinStorage.findBundledExecutable('ffmpeg.exe') ?? 'ffmpeg.exe';
      final proc = await Process.start(ffmpeg, [
        '-y',
        '-i',
        uri,
        '-an',
        '-vcodec',
        'mjpeg',
        '-frames:v',
        '1',
        '-f',
        'image2pipe',
        'pipe:1',
      ]);
      final bytes = <int>[];
      await proc.stdout.forEach(bytes.addAll);
      await proc.stderr.drain<void>();
      final code = await proc.exitCode;
      if (code == 0 && bytes.length > 64) {
        return Uint8List.fromList(bytes);
      }
    } catch (_) {}
    return null;
  }

  Future<void> _probeMetadata(String uri) async {
    try {
      final ffmpeg = WinStorage.findBundledExecutable('ffmpeg.exe') ?? 'ffmpeg.exe';
      final res = await Process.run(ffmpeg, ['-i', uri]);
      final stderr = '${res.stderr}';

      final durMatch = RegExp(
        r'Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)',
      ).firstMatch(stderr);
      if (durMatch != null) {
        final h = int.tryParse(durMatch.group(1)!) ?? 0;
        final m = int.tryParse(durMatch.group(2)!) ?? 0;
        final s = double.tryParse(durMatch.group(3)!) ?? 0.0;
        _durationMs = ((h * 3600 + m * 60 + s) * 1000).round();
      }

      if (_isVideo) {
        final dimMatch = RegExp(
          r'Video:.*?,\s*(\d{2,5})x(\d{2,5})',
        ).firstMatch(stderr);
        if (dimMatch != null) {
          _videoWidth = int.tryParse(dimMatch.group(1)!) ?? 0;
          _videoHeight = int.tryParse(dimMatch.group(2)!) ?? 0;
        }
      }
    } catch (_) {}
  }

  Future<void> _startProcessAt(int startMs) async {
    await _stopProcess();
    final ffplay = WinStorage.findBundledExecutable('ffplay.exe') ?? 'ffplay.exe';
    final posSec = (startMs / 1000.0).toStringAsFixed(2);
    final volStr = _volume.toStringAsFixed(2);
    final speedStr = _speed.toStringAsFixed(2);

    final isRemote =
        _currentUri.startsWith('https://') || _currentUri.startsWith('http://');
    final args = <String>[
      '-autoexit',
      '-loglevel',
      'error',
      if (isRemote) ...[
        '-reconnect',
        '1',
        '-reconnect_streamed',
        '1',
        '-reconnect_delay_max',
        '2',
        '-user_agent',
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0',
      ],
      if (!_isVideo) '-nodisp',
      if (_isVideo) ...['-window_title', 'YT Flow Player - $_title'],
      if (startMs > 0) ...['-ss', posSec],
      if (_isVideo && (_speed - 1.0).abs() > 0.01) ...[
        '-vf',
        'setpts=PTS/$speedStr',
      ],
      '-af',
      'atempo=$speedStr,volume=$volStr',
      _currentUri,
    ];

    try {
      _intentionalStop = false;
      final proc = await Process.start(ffplay, args);
      _proc = proc;
      _isPlaying = true;
      _lastTickEpochMs = DateTime.now().millisecondsSinceEpoch;
      _startTickTimer();
      _emitState(type: 'prepared');

      final errBuf = StringBuffer();
      proc.stderr.transform(utf8.decoder).listen(errBuf.write);

      unawaited(proc.exitCode.then((code) {
        if (_proc != proc) return;
        _proc = null;
        _tickTimer?.cancel();
        _tickTimer = null;

        if (_intentionalStop) {
          return;
        }

        _updatePositionClock();
        _isPlaying = false;
        if (code != 0 && errBuf.isNotEmpty) {
          _emitError(errBuf.toString().trim());
        } else {
          if (_durationMs > 0) {
            _positionMs = _durationMs;
          }
          _emitState(type: 'completed');
        }
      }));
    } catch (e) {
      _isPlaying = false;
      _emitError('Playback engine unavailable (ffplay.exe): $e');
    }
  }

  Future<void> _stopProcess() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    final proc = _proc;
    if (proc != null) {
      _intentionalStop = true;
      if (_isSuspended) {
        _suspendOrResumeProc(proc, suspend: false);
        _isSuspended = false;
      }
      _proc = null;
      proc.kill(ProcessSignal.sigkill);
    }
  }

  static bool _suspendOrResumeProc(Process proc, {required bool suspend}) {
    if (!Platform.isWindows) return false;
    try {
      final k32 = DynamicLibrary.open('kernel32.dll');
      final ntdll = DynamicLibrary.open('ntdll.dll');
      final openProcess =
          k32.lookupFunction<_OpenProcessNative, _OpenProcessDart>('OpenProcess');
      final closeHandle =
          k32.lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');
      final fn = ntdll.lookupFunction<_NtProcNative, _NtProcDart>(
        suspend ? 'NtSuspendProcess' : 'NtResumeProcess',
      );
      const processSuspendResume = 0x0800;
      final handle = openProcess(processSuspendResume, 0, proc.pid);
      if (handle == 0) return false;
      try {
        return fn(handle) == 0;
      } finally {
        closeHandle(handle);
      }
    } catch (_) {
      return false;
    }
  }

  void _startTickTimer() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(milliseconds: 350), (_) {
      if (!_isPlaying) return;
      _updatePositionClock();
      _emitState(type: 'progress');
    });
  }

  void _updatePositionClock() {
    if (!_isPlaying) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final delta = ((now - _lastTickEpochMs) * _speed).round();
    _lastTickEpochMs = now;
    if (delta > 0) {
      _positionMs += delta;
      if (_durationMs > 0 && _positionMs > _durationMs) {
        _positionMs = _durationMs;
      }
    }
  }

  Map<String, dynamic> _snapshot() => {
        'ok': true,
        'isPlaying': _isPlaying,
        'positionMs': _positionMs,
        'durationMs': _durationMs,
        'videoWidth': _videoWidth,
        'videoHeight': _videoHeight,
        'speed': _speed,
      };

  void _emitState({required String type}) {
    if (_events.isClosed) return;
    _events.add({
      'type': type,
      'isPlaying': _isPlaying,
      'positionMs': _positionMs,
      'durationMs': _durationMs,
      if (_videoWidth > 0) 'videoWidth': _videoWidth,
      if (_videoHeight > 0) 'videoHeight': _videoHeight,
      'speed': _speed,
    });
  }

  void _emitError(String msg) {
    if (_events.isClosed) return;
    _events.add({
      'type': 'error',
      'message': msg,
    });
  }
}
