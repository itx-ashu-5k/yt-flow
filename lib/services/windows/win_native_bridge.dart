import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/constants/app_constants.dart';
import '../native_bridge.dart';
import 'win_cookie_store.dart';
import 'win_download_manager.dart';
import 'win_extractor.dart';
import 'win_media_player.dart';
import 'win_pro_vault.dart';
import 'win_storage.dart';

/// Pure-Dart + Win32 implementation of every [NativeBridge] method for Windows.
class WinNativeBridge {
  WinNativeBridge._();
  static final WinNativeBridge instance = WinNativeBridge._();

  final StreamController<int> _updateProgress = StreamController<int>.broadcast();

  Stream<Map<dynamic, dynamic>> downloadEvents() =>
      WinDownloadManager.instance.events;

  Stream<int> updateProgressEvents() => _updateProgress.stream;

  Stream<Map<dynamic, dynamic>> playerEvents() =>
      WinMediaPlayer.instance.events;

  Future<Map<dynamic, dynamic>> analyzeInput(String input) =>
      WinExtractor.analyzeInput(input);

  Future<Map<dynamic, dynamic>> searchYouTube(String query) =>
      WinExtractor.searchYouTube(query);

  Future<Map<dynamic, dynamic>> getTrendingVideos() =>
      WinExtractor.getTrendingVideos();

  Future<Map<dynamic, dynamic>> getKioskFeed(String kioskId, {String? region}) =>
      WinExtractor.getKioskFeed(kioskId, region: region);

  Future<Map<dynamic, dynamic>> setCookies(
    String raw, {
    String defaultDomain = 'instagram.com',
  }) =>
      WinCookieStore.setRawCookies(raw, defaultDomain: defaultDomain);

  Future<Map<dynamic, dynamic>> getCookiesStatus() =>
      WinCookieStore.getSummary();

  Future<Map<dynamic, dynamic>> clearCookies() => WinCookieStore.clear();

  Future<void> enqueueDownload(Map<String, dynamic> payload) =>
      WinDownloadManager.instance.enqueue(payload, isResume: false);

  Future<void> pauseDownload(String id) =>
      WinDownloadManager.instance.pause(id);

  Future<void> resumeDownload(Map<String, dynamic> payload) =>
      WinDownloadManager.instance.enqueue(payload, isResume: true);

  Future<void> cancelDownload(String id) =>
      WinDownloadManager.instance.cancel(id);

  Future<void> updateServicePrefs(Map<String, dynamic> prefs) async {
    WinDownloadManager.instance.updatePrefs(prefs);
  }

  Future<bool> openExternalUrl(String url) => WinStorage.openUrl(url);

  Future<bool> openFile(String uri, String mimeType) =>
      WinStorage.openFile(uri);

  Future<bool> revealInExplorer(String path) => WinStorage.revealInExplorer(
        path.isEmpty ? WinStorage.getPublicBaseDir().path : path,
      );

  Future<bool> shareFile(String uri, String mimeType, String title) =>
      WinStorage.revealInExplorer(uri);

  Future<bool> shareText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  }

  Future<bool> deleteFile(String uri) async {
    if (uri.isEmpty) return false;
    try {
      final f = File(uri);
      if (await f.exists()) {
        await f.delete();
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<bool> fileExists(String uri) async {
    if (uri.isEmpty) return false;
    return File(uri).exists();
  }

  Future<List<String>> findMissingFiles(List<Map<String, String>> items) async {
    final missing = <String>[];
    for (final entry in items) {
      final id = entry['id'] ?? '';
      final uri = entry['uri'] ?? '';
      if (id.isEmpty) continue;
      if (uri.isEmpty || !await File(uri).exists()) {
        missing.add(id);
      }
    }
    return missing;
  }

  Future<StorageInfo> getStorageInfo() async {
    final tempBytes = await WinStorage.getTempCacheBytes();
    final freeBytes = await WinStorage.getFreeDiskBytes();
    return StorageInfo(tempCacheBytes: tempBytes, freeBytes: freeBytes);
  }

  Future<int> clearTempCache() => WinStorage.clearTempCache();

  Future<bool> requestPermissions() async => true;

  Future<Map<dynamic, dynamic>> checkForUpdate(
    String manifestUrl, {
    bool forceFresh = false,
  }) async {
    final uri = Uri.tryParse(manifestUrl);
    if (uri == null) return const {};

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final sep = uri.hasQuery ? '&' : '?';
      final fetchUri = forceFresh
          ? Uri.parse('$manifestUrl${sep}_t=${DateTime.now().millisecondsSinceEpoch}')
          : uri;
      final req = await client.getUrl(fetchUri);
      req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final resp = await req.close();
      if (resp.statusCode >= 400) return const {};
      final body = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) return const {};
      return parseUpdateManifestMap(decoded);
    } catch (_) {
      return const {};
    } finally {
      client.close();
    }
  }

  /// Parses `version.json` into the exact map schema consumed by [AppUpdateInfo.fromMap].
  static Map<String, dynamic> parseUpdateManifestMap(Map<dynamic, dynamic> decoded) {
    final winNode =
        decoded['windows'] is Map ? decoded['windows'] as Map : const {};
    final latestVersion =
        '${winNode['version'] ?? decoded['latestVersion'] ?? AppConstants.appVersion}';
    final latestCode = (decoded['versionCode'] as num?)?.toInt() ?? 0;
    final hasNewer =
        _compareSemver(latestVersion, AppConstants.appVersion) > 0 ||
            latestCode > AppConstants.appBuildNumber;

    final downloadUrl =
        '${winNode['setup'] ?? winNode['zip'] ?? decoded['downloadUrl'] ?? ''}';
    final changelog =
        '${decoded['changelog'] ?? decoded['releaseNotes'] ?? ''}';
    return {
      'hasUpdate': hasNewer && downloadUrl.isNotEmpty,
      'currentVersion': AppConstants.appVersion,
      'currentVersionCode': AppConstants.appBuildNumber,
      'latestVersion': latestVersion,
      'versionCode': latestCode,
      'changelog': changelog,
      'apkUrl': downloadUrl,
      'downloadUrl': downloadUrl,
      'releaseNotes': changelog,
      'canInstallPackages': true,
    };
  }

  Future<String> downloadAndInstallUpdate(String installerUrl) async {
    if (installerUrl.isEmpty) return '';
    final uri = Uri.tryParse(installerUrl);
    if (uri == null) return '';

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 25);
    try {
      final partsDir = await WinStorage.getPartsDir();
      final name = uri.pathSegments.isNotEmpty
          ? uri.pathSegments.last
          : 'YT-Flow-Setup.exe';
      final outFile = File(p.join(partsDir.path, name));

      final req = await client.getUrl(uri);
      final resp = await req.close();
      if (resp.statusCode >= 400) return '';

      final total = resp.contentLength;
      int done = 0;
      final sink = outFile.openWrite();
      await for (final chunk in resp) {
        sink.add(chunk);
        done += chunk.length;
        if (total > 0 && !_updateProgress.isClosed) {
          _updateProgress.add(((done * 100) / total).round().clamp(0, 100));
        }
      }
      await sink.close();
      if (!_updateProgress.isClosed) _updateProgress.add(100);

      if (outFile.path.toLowerCase().endsWith('.exe')) {
        await Process.start(outFile.path, const []);
      } else {
        await WinStorage.revealInExplorer(outFile.path);
      }
      return outFile.path;
    } catch (_) {
      return '';
    } finally {
      client.close();
    }
  }

  Future<Map<dynamic, dynamic>> getProStatus() => WinProVault.getProStatus();

  Future<Map<dynamic, dynamic>> activateProKey(String key) =>
      WinProVault.activateProKey(key);

  Future<Map<dynamic, dynamic>> clearProKey() => WinProVault.clearProKey();

  Future<bool> consumePendingProRoute() async => false;

  Future<bool> consumePendingVaultRoute() async => false;

  Future<Map<dynamic, dynamic>> vaultGetStatus() => WinProVault.vaultGetStatus();

  Future<Map<dynamic, dynamic>> vaultSetupPin({
    required String pin,
    required String question,
    required String answer,
  }) =>
      WinProVault.vaultSetupPin(pin: pin, question: question, answer: answer);

  Future<Map<dynamic, dynamic>> vaultVerifyPin(String pin) =>
      WinProVault.vaultVerifyPin(pin);

  Future<Map<dynamic, dynamic>> vaultChangePin({
    required String oldPin,
    required String newPin,
  }) =>
      WinProVault.vaultChangePin(oldPin: oldPin, newPin: newPin);

  Future<Map<dynamic, dynamic>> vaultUpdateSecurityQuestion({
    required String pin,
    required String question,
    required String answer,
  }) =>
      WinProVault.vaultUpdateSecurityQuestion(
        pin: pin,
        question: question,
        answer: answer,
      );

  Future<Map<dynamic, dynamic>> vaultResetWithSecurityAnswer({
    required String answer,
    required String newPin,
  }) =>
      WinProVault.vaultResetWithSecurityAnswer(answer: answer, newPin: newPin);

  Future<Map<dynamic, dynamic>> vaultWipeAndReset({bool keepPin = false}) =>
      WinProVault.vaultWipeAndReset(keepPin: keepPin);

  Future<Map<dynamic, dynamic>> vaultMoveToPublic({
    required String uri,
    required String title,
    required String format,
    required String mediaKind,
    required String locationMode,
  }) =>
      WinProVault.vaultMoveToPublic(
        uri: uri,
        title: title,
        format: format,
        mediaKind: mediaKind,
      );

  Future<Map<dynamic, dynamic>> vaultMoveToPrivate({
    required String uri,
    required String format,
    required String mediaKind,
  }) =>
      WinProVault.vaultMoveToPrivate(
        uri: uri,
        format: format,
        mediaKind: mediaKind,
      );

  Future<List<Map<dynamic, dynamic>>> vaultPickAndHideMedia() =>
      WinProVault.vaultPickAndHideMedia();

  Future<int> vaultDeleteExternalUris(List<String> uris) async {
    int count = 0;
    for (final u in uris) {
      if (await deleteFile(u)) count++;
    }
    return count;
  }

  Future<void> setSecureScreen(bool secure) async {}

  Future<bool> openUpiPayment() async => false;

  Future<bool> openEmailSupport({
    required String email,
    String subject = 'YT Flow Support',
  }) async {
    final encodedSubject = Uri.encodeComponent(subject);
    return WinStorage.openUrl('mailto:$email?subject=$encodedSubject');
  }

  Future<String> getDeviceReferralCode() => WinProVault.getDeviceReferralCode();

  Future<Map<dynamic, dynamic>> loadMedia({
    required String uri,
    required bool isVideo,
    double speed = 1.0,
    String title = 'YT Flow Media',
  }) =>
      WinMediaPlayer.instance.load(
        uri: uri,
        isVideo: isVideo,
        speed: speed,
        title: title,
      );

  Future<Map<dynamic, dynamic>> playMedia() => WinMediaPlayer.instance.play();

  Future<Map<dynamic, dynamic>> pauseMedia() => WinMediaPlayer.instance.pause();

  Future<Map<dynamic, dynamic>> seekMedia(int positionMs) =>
      WinMediaPlayer.instance.seek(positionMs);

  Future<Map<dynamic, dynamic>> setMediaSpeed(double speed) =>
      WinMediaPlayer.instance.setSpeed(speed);

  Future<void> disposeMedia() => WinMediaPlayer.instance.dispose();

  Future<double> getMediaVolume() => WinMediaPlayer.instance.getVolume();

  Future<double> setMediaVolume(double volume) =>
      WinMediaPlayer.instance.setVolume(volume);

  Future<void> setWindowBrightness(double brightness) async {}

  Future<Uint8List?> getMediaArtwork(String uri) =>
      WinMediaPlayer.instance.getArtwork(uri);

  Future<Uint8List?> readMediaBytes(String uri) async {
    if (uri.isEmpty) return null;
    try {
      final f = File(uri);
      if (await f.exists()) return await f.readAsBytes();
    } catch (_) {}
    return null;
  }

  static int _compareSemver(String a, String b) {
    final pa = a.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final pb = b.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }
}
