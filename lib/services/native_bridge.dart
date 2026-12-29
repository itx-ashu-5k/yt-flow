import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'windows/win_native_bridge.dart';

/// Storage summary returned by native layer.
class StorageInfo {
  final int tempCacheBytes;
  final int freeBytes;

  const StorageInfo({
    required this.tempCacheBytes,
    required this.freeBytes,
  });
}

/// Bridge to YT Flow's native engine (Android Kotlin NewPipe/MediaMuxer/LAME OR
/// Windows pure-Dart + yt-dlp/ffmpeg/DPAPI engine).
class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static bool get _isWindows => !kIsWeb && Platform.isWindows;

  static const MethodChannel _channel = MethodChannel('com.ashish.ytflow/native');
  static const EventChannel _downloadEvents =
      EventChannel('com.ashish.ytflow/download_events');
  static const EventChannel _updateEvents =
      EventChannel('com.ashish.ytflow/update_events');
  static const EventChannel _playerEvents =
      EventChannel('com.ashish.ytflow/player_events');

  Stream<Map<dynamic, dynamic>> downloadEvents() {
    if (_isWindows) return WinNativeBridge.instance.downloadEvents();
    return _downloadEvents
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<dynamic, dynamic>>();
  }

  Stream<int> updateProgressEvents() {
    if (_isWindows) return WinNativeBridge.instance.updateProgressEvents();
    return _updateEvents
        .receiveBroadcastStream()
        .where((event) => event is num)
        .map((event) => (event as num).toInt());
  }

  Stream<Map<dynamic, dynamic>> playerEvents() {
    if (_isWindows) return WinNativeBridge.instance.playerEvents();
    return _playerEvents
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<dynamic, dynamic>>();
  }

  Future<Map<dynamic, dynamic>> analyzeInput(String input) async {
    if (_isWindows) return WinNativeBridge.instance.analyzeInput(input);
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'analyzeInput',
      {'input': input},
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> searchYouTube(String query) async {
    if (_isWindows) return WinNativeBridge.instance.searchYouTube(query);
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'searchYouTube',
      {'query': query},
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> getTrendingVideos() async {
    if (_isWindows) return WinNativeBridge.instance.getTrendingVideos();
    final result =
        await _channel.invokeMethod<Map<dynamic, dynamic>>('getTrendingVideos');
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> getKioskFeed(
    String kioskId, {
    String? region,
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.getKioskFeed(kioskId, region: region);
    }
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'getKioskFeed',
      {
        'kioskId': kioskId,
        if (region != null && region.trim().isNotEmpty) 'region': region.trim(),
      },
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> setCookies(
    String raw, {
    String defaultDomain = 'instagram.com',
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.setCookies(
        raw,
        defaultDomain: defaultDomain,
      );
    }
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'setCookies',
      {'raw': raw, 'defaultDomain': defaultDomain},
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> getCookiesStatus() async {
    if (_isWindows) return WinNativeBridge.instance.getCookiesStatus();
    final result =
        await _channel.invokeMethod<Map<dynamic, dynamic>>('getCookiesStatus');
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> clearCookies() async {
    if (_isWindows) return WinNativeBridge.instance.clearCookies();
    final result =
        await _channel.invokeMethod<Map<dynamic, dynamic>>('clearCookies');
    return result ?? const {};
  }

  Future<void> enqueueDownload(Map<String, dynamic> payload) async {
    if (_isWindows) {
      await WinNativeBridge.instance.enqueueDownload(payload);
      return;
    }
    await _channel.invokeMethod<bool>('enqueueDownload', payload);
  }

  Future<void> pauseDownload(String id) async {
    if (_isWindows) {
      await WinNativeBridge.instance.pauseDownload(id);
      return;
    }
    await _channel.invokeMethod<bool>('pauseDownload', {'id': id});
  }

  Future<void> resumeDownload(Map<String, dynamic> payload) async {
    if (_isWindows) {
      await WinNativeBridge.instance.resumeDownload(payload);
      return;
    }
    await _channel.invokeMethod<bool>('resumeDownload', payload);
  }

  Future<void> cancelDownload(String id) async {
    if (_isWindows) {
      await WinNativeBridge.instance.cancelDownload(id);
      return;
    }
    await _channel.invokeMethod<bool>('cancelDownload', {'id': id});
  }

  Future<void> updateServicePrefs({
    required int defaultVideoRes,
    required String defaultVideoFormat,
    required String defaultAudioFormat,
    required int defaultAudioBitrate,
    required String locationMode,
    required bool wifiOnly,
    required bool notificationsEnabled,
    int maxConcurrentDownloads = 3,
  }) async {
    final prefs = {
      'defaultVideoRes': defaultVideoRes,
      'defaultVideoFormat': defaultVideoFormat,
      'defaultAudioFormat': defaultAudioFormat,
      'defaultAudioBitrate': defaultAudioBitrate,
      'locationMode': locationMode,
      'wifiOnly': wifiOnly,
      'notificationsEnabled': notificationsEnabled,
      'maxConcurrentDownloads': maxConcurrentDownloads,
    };
    if (_isWindows) {
      await WinNativeBridge.instance.updateServicePrefs(prefs);
      return;
    }
    await _channel.invokeMethod<bool>('updateServicePrefs', prefs);
  }

  Future<bool> openExternalUrl(String url) async {
    if (_isWindows) return WinNativeBridge.instance.openExternalUrl(url);
    return await _channel.invokeMethod<bool>('openExternalUrl', {'url': url}) ??
        false;
  }

  Future<bool> openFile(String uri, String mimeType) async {
    if (_isWindows) return WinNativeBridge.instance.openFile(uri, mimeType);
    return await _channel.invokeMethod<bool>('openFile', {
          'uri': uri,
          'mimeType': mimeType,
        }) ??
        false;
  }

  Future<bool> revealInExplorer(String path) async {
    if (_isWindows) return WinNativeBridge.instance.revealInExplorer(path);
    return false;
  }

  Future<bool> shareFile(String uri, String mimeType, String title) async {
    if (_isWindows) {
      return WinNativeBridge.instance.shareFile(uri, mimeType, title);
    }
    return await _channel.invokeMethod<bool>('shareFile', {
          'uri': uri,
          'mimeType': mimeType,
          'title': title,
        }) ??
        false;
  }

  Future<bool> shareText(String text, {String subject = 'YT Flow'}) async {
    if (_isWindows) return WinNativeBridge.instance.shareText(text);
    return await _channel.invokeMethod<bool>('shareText', {
          'text': text,
          'subject': subject,
        }) ??
        false;
  }

  Future<bool> deleteFile(String uri) async {
    if (_isWindows) return WinNativeBridge.instance.deleteFile(uri);
    return await _channel.invokeMethod<bool>('deleteFile', {'uri': uri}) ?? false;
  }

  Future<bool> fileExists(String uri) async {
    if (_isWindows) return WinNativeBridge.instance.fileExists(uri);
    return await _channel.invokeMethod<bool>('fileExists', {'uri': uri}) ?? false;
  }

  Future<List<String>> findMissingFiles(List<Map<String, String>> items) async {
    if (_isWindows) return WinNativeBridge.instance.findMissingFiles(items);
    final res = await _channel.invokeMethod<List<dynamic>>(
      'findMissingFiles',
      {'items': items},
    );
    return res?.whereType<String>().toList() ?? const [];
  }

  Future<StorageInfo> getStorageInfo() async {
    if (_isWindows) return WinNativeBridge.instance.getStorageInfo();
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('getStorageInfo');
    return StorageInfo(
      tempCacheBytes: (res?['tempCacheBytes'] as num?)?.toInt() ?? 0,
      freeBytes: (res?['freeBytes'] as num?)?.toInt() ?? 0,
    );
  }

  Future<int> clearTempCache() async {
    if (_isWindows) return WinNativeBridge.instance.clearTempCache();
    return (await _channel.invokeMethod<num>('clearTempCache'))?.toInt() ?? 0;
  }

  Future<bool> requestPermissions() async {
    if (_isWindows) return WinNativeBridge.instance.requestPermissions();
    return await _channel.invokeMethod<bool>('requestPermissions') ?? true;
  }

  Future<Map<dynamic, dynamic>> checkForUpdate(
    String manifestUrl, {
    bool forceFresh = false,
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance
          .checkForUpdate(manifestUrl, forceFresh: forceFresh);
    }
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'checkForUpdate',
      {
        'manifestUrl': manifestUrl,
        'forceFresh': forceFresh,
      },
    );
    return result ?? const {};
  }

  Future<String> downloadAndInstallUpdate(String apkUrl) async {
    if (_isWindows) {
      return WinNativeBridge.instance.downloadAndInstallUpdate(apkUrl);
    }
    return await _channel.invokeMethod<String>(
          'downloadAndInstallUpdate',
          {'apkUrl': apkUrl},
        ) ??
        '';
  }

  Future<Map<dynamic, dynamic>> getProStatus() async {
    if (_isWindows) return WinNativeBridge.instance.getProStatus();
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('getProStatus');
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> activateProKey(String key) async {
    if (_isWindows) return WinNativeBridge.instance.activateProKey(key);
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'activateProKey',
      {'key': key},
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> clearProKey() async {
    if (_isWindows) return WinNativeBridge.instance.clearProKey();
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('clearProKey');
    return result ?? const {};
  }

  Future<bool> consumePendingProRoute() async {
    if (_isWindows) return WinNativeBridge.instance.consumePendingProRoute();
    return await _channel.invokeMethod<bool>('consumePendingProRoute') ?? false;
  }

  Future<bool> consumePendingVaultRoute() async {
    if (_isWindows) return WinNativeBridge.instance.consumePendingVaultRoute();
    return await _channel.invokeMethod<bool>('consumePendingVaultRoute') ?? false;
  }

  Future<Map<dynamic, dynamic>> vaultGetStatus() async {
    if (_isWindows) return WinNativeBridge.instance.vaultGetStatus();
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('vaultGetStatus');
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultSetupPin({
    required String pin,
    required String question,
    required String answer,
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.vaultSetupPin(
        pin: pin,
        question: question,
        answer: answer,
      );
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultSetupPin',
      {'pin': pin, 'question': question, 'answer': answer},
    );
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultVerifyPin(String pin) async {
    if (_isWindows) return WinNativeBridge.instance.vaultVerifyPin(pin);
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultVerifyPin',
      {'pin': pin},
    );
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultChangePin({
    required String oldPin,
    required String newPin,
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.vaultChangePin(oldPin: oldPin, newPin: newPin);
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultChangePin',
      {'oldPin': oldPin, 'newPin': newPin},
    );
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultUpdateSecurityQuestion({
    required String pin,
    required String question,
    required String answer,
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.vaultUpdateSecurityQuestion(
        pin: pin,
        question: question,
        answer: answer,
      );
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultUpdateSecurityQuestion',
      {'pin': pin, 'question': question, 'answer': answer},
    );
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultResetWithSecurityAnswer({
    required String answer,
    required String newPin,
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.vaultResetWithSecurityAnswer(
        answer: answer,
        newPin: newPin,
      );
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultResetWithSecurityAnswer',
      {'answer': answer, 'newPin': newPin},
    );
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultWipeAndReset({bool keepPin = false}) async {
    if (_isWindows) {
      return WinNativeBridge.instance.vaultWipeAndReset(keepPin: keepPin);
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultWipeAndReset',
      {'keepPin': keepPin},
    );
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultMoveToPublic({
    required String uri,
    required String title,
    required String format,
    required String mimeType,
    required String mediaKind,
    required String locationMode,
    required String artist,
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.vaultMoveToPublic(
        uri: uri,
        title: title,
        format: format,
        mediaKind: mediaKind,
        locationMode: locationMode,
      );
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultMoveToPublic',
      {
        'uri': uri,
        'title': title,
        'format': format,
        'mimeType': mimeType,
        'mediaKind': mediaKind,
        'locationMode': locationMode,
        'artist': artist,
      },
    );
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultMoveToPrivate({
    required String uri,
    required String format,
    required String mediaKind,
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.vaultMoveToPrivate(
        uri: uri,
        format: format,
        mediaKind: mediaKind,
      );
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultMoveToPrivate',
      {
        'uri': uri,
        'format': format,
        'mediaKind': mediaKind,
      },
    );
    return res ?? const {};
  }

  Future<List<Map<dynamic, dynamic>>> vaultPickAndHideMedia() async {
    if (_isWindows) return WinNativeBridge.instance.vaultPickAndHideMedia();
    final res = await _channel.invokeMethod<List<dynamic>>('vaultPickAndHideMedia');
    return res?.whereType<Map<dynamic, dynamic>>().toList() ?? const [];
  }

  Future<int> vaultDeleteExternalUris(List<String> uris) async {
    if (_isWindows) return WinNativeBridge.instance.vaultDeleteExternalUris(uris);
    return await _channel.invokeMethod<int>(
          'vaultDeleteExternalUris',
          {'uris': uris},
        ) ??
        0;
  }

  Future<void> setSecureScreen(bool secure) async {
    if (_isWindows) return WinNativeBridge.instance.setSecureScreen(secure);
    await _channel.invokeMethod<bool>('setSecureScreen', {'secure': secure});
  }

  Future<bool> openUpiPayment({
    required String upiId,
    required String payeeName,
    String amount = '',
    String note = 'YT Flow',
  }) async {
    if (_isWindows) return WinNativeBridge.instance.openUpiPayment();
    return await _channel.invokeMethod<bool>('openUpiPayment', {
          'upiId': upiId,
          'payeeName': payeeName,
          'amount': amount,
          'note': note,
        }) ??
        false;
  }

  Future<bool> openEmailSupport({
    required String email,
    String subject = 'YT Flow Support',
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.openEmailSupport(
        email: email,
        subject: subject,
      );
    }
    return await _channel.invokeMethod<bool>('openEmailSupport', {
          'email': email,
          'subject': subject,
        }) ??
        false;
  }

  Future<String> getDeviceReferralCode() async {
    if (_isWindows) return WinNativeBridge.instance.getDeviceReferralCode();
    return await _channel.invokeMethod<String>('getDeviceReferralCode') ?? '';
  }

  Future<Map<dynamic, dynamic>> loadMedia({
    required String uri,
    required bool isVideo,
    double speed = 1.0,
    String title = 'YT Flow Media',
    String artist = 'YT Flow',
    bool isPrivate = false,
  }) async {
    if (_isWindows) {
      return WinNativeBridge.instance.loadMedia(
        uri: uri,
        isVideo: isVideo,
        speed: speed,
        title: title,
      );
    }
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'playerLoad',
      {
        'uri': uri,
        'isVideo': isVideo,
        'speed': speed,
        'title': title,
        'artist': artist,
        'isPrivate': isPrivate,
      },
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> playMedia() async {
    if (_isWindows) return WinNativeBridge.instance.playMedia();
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('playerPlay');
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> pauseMedia() async {
    if (_isWindows) return WinNativeBridge.instance.pauseMedia();
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('playerPause');
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> seekMedia(int positionMs) async {
    if (_isWindows) return WinNativeBridge.instance.seekMedia(positionMs);
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'playerSeek',
      {'positionMs': positionMs},
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> setMediaSpeed(double speed) async {
    if (_isWindows) return WinNativeBridge.instance.setMediaSpeed(speed);
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'playerSetSpeed',
      {'speed': speed},
    );
    return result ?? const {};
  }

  Future<void> disposeMedia() async {
    if (_isWindows) return WinNativeBridge.instance.disposeMedia();
    await _channel.invokeMethod<bool>('playerDispose');
  }

  Future<double> getMediaVolume() async {
    if (_isWindows) return WinNativeBridge.instance.getMediaVolume();
    return (await _channel.invokeMethod<num>('playerGetVolume'))?.toDouble() ??
        0.5;
  }

  Future<double> setMediaVolume(double volume) async {
    if (_isWindows) return WinNativeBridge.instance.setMediaVolume(volume);
    return (await _channel.invokeMethod<num>(
          'playerSetVolume',
          {'volume': volume},
        ))?.toDouble() ??
        volume;
  }

  Future<void> setWindowBrightness(double brightness) async {
    if (_isWindows) return WinNativeBridge.instance.setWindowBrightness(brightness);
    await _channel.invokeMethod<bool>(
      'playerSetBrightness',
      {'brightness': brightness},
    );
  }

  Future<Uint8List?> getMediaArtwork(String uri) async {
    if (_isWindows) return WinNativeBridge.instance.getMediaArtwork(uri);
    return await _channel.invokeMethod<Uint8List>('getMediaArtwork', {'uri': uri});
  }

  Future<Uint8List?> readMediaBytes(String uri) async {
    if (_isWindows) return WinNativeBridge.instance.readMediaBytes(uri);
    return await _channel.invokeMethod<Uint8List>('readMediaBytes', {'uri': uri});
  }
}
