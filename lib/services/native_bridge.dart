import 'package:flutter/services.dart';

/// Storage summary returned by native Android layer.
class StorageInfo {
  final int tempCacheBytes;
  final int freeBytes;

  const StorageInfo({
    required this.tempCacheBytes,
    required this.freeBytes,
  });
}

/// Bridge to YT Flow's Kotlin NewPipeExtractor, MediaMuxer, LAME MP3, and Service engine.
class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const MethodChannel _channel = MethodChannel('com.ashish.ytflow/native');
  static const EventChannel _downloadEvents =
      EventChannel('com.ashish.ytflow/download_events');
  static const EventChannel _updateEvents =
      EventChannel('com.ashish.ytflow/update_events');
  static const EventChannel _playerEvents =
      EventChannel('com.ashish.ytflow/player_events');

  Stream<Map<dynamic, dynamic>> downloadEvents() {
    return _downloadEvents
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<dynamic, dynamic>>();
  }

  Stream<int> updateProgressEvents() {
    return _updateEvents
        .receiveBroadcastStream()
        .where((event) => event is num)
        .map((event) => (event as num).toInt());
  }

  Stream<Map<dynamic, dynamic>> playerEvents() {
    return _playerEvents
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<dynamic, dynamic>>();
  }

  Future<Map<dynamic, dynamic>> analyzeInput(String input) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'analyzeInput',
      {'input': input},
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> searchYouTube(String query) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'searchYouTube',
      {'query': query},
    );
    return result ?? const {};
  }

  Future<void> enqueueDownload(Map<String, dynamic> payload) async {
    await _channel.invokeMethod<bool>('enqueueDownload', payload);
  }

  Future<void> pauseDownload(String id) async {
    await _channel.invokeMethod<bool>('pauseDownload', {'id': id});
  }

  Future<void> resumeDownload(Map<String, dynamic> payload) async {
    await _channel.invokeMethod<bool>('resumeDownload', payload);
  }

  Future<void> cancelDownload(String id) async {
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
  }) async {
    await _channel.invokeMethod<bool>('updateServicePrefs', {
      'defaultVideoRes': defaultVideoRes,
      'defaultVideoFormat': defaultVideoFormat,
      'defaultAudioFormat': defaultAudioFormat,
      'defaultAudioBitrate': defaultAudioBitrate,
      'locationMode': locationMode,
      'wifiOnly': wifiOnly,
      'notificationsEnabled': notificationsEnabled,
    });
  }

  Future<bool> openInAppBrowser({String? url}) async {
    return await _channel.invokeMethod<bool>(
          'openInAppBrowser',
          {'url': url ?? ''},
        ) ??
        false;
  }

  Future<bool> openExternalUrl(String url) async {
    return await _channel.invokeMethod<bool>('openExternalUrl', {'url': url}) ??
        false;
  }

  Future<bool> openFile(String uri, String mimeType) async {
    return await _channel.invokeMethod<bool>('openFile', {
          'uri': uri,
          'mimeType': mimeType,
        }) ??
        false;
  }

  Future<bool> shareFile(String uri, String mimeType, String title) async {
    return await _channel.invokeMethod<bool>('shareFile', {
          'uri': uri,
          'mimeType': mimeType,
          'title': title,
        }) ??
        false;
  }

  Future<bool> shareText(String text, {String subject = 'YT Flow'}) async {
    return await _channel.invokeMethod<bool>('shareText', {
          'text': text,
          'subject': subject,
        }) ??
        false;
  }

  Future<bool> deleteFile(String uri) async {
    return await _channel.invokeMethod<bool>('deleteFile', {'uri': uri}) ?? false;
  }

  Future<bool> fileExists(String uri) async {
    return await _channel.invokeMethod<bool>('fileExists', {'uri': uri}) ?? false;
  }

  Future<List<String>> findMissingFiles(List<Map<String, String>> items) async {
    final res = await _channel.invokeMethod<List<dynamic>>(
      'findMissingFiles',
      {'items': items},
    );
    return res?.whereType<String>().toList() ?? const [];
  }

  Future<StorageInfo> getStorageInfo() async {
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('getStorageInfo');
    return StorageInfo(
      tempCacheBytes: (res?['tempCacheBytes'] as num?)?.toInt() ?? 0,
      freeBytes: (res?['freeBytes'] as num?)?.toInt() ?? 0,
    );
  }

  Future<int> clearTempCache() async {
    return (await _channel.invokeMethod<num>('clearTempCache'))?.toInt() ?? 0;
  }

  Future<bool> requestPermissions() async {
    return await _channel.invokeMethod<bool>('requestPermissions') ?? true;
  }

  Future<Map<dynamic, dynamic>> checkForUpdate(
    String manifestUrl, {
    bool forceFresh = false,
  }) async {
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
    return await _channel.invokeMethod<String>(
          'downloadAndInstallUpdate',
          {'apkUrl': apkUrl},
        ) ??
        '';
  }

  Future<Map<dynamic, dynamic>> getProStatus() async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('getProStatus');
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> activateProKey(String key) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'activateProKey',
      {'key': key},
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> clearProKey() async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('clearProKey');
    return result ?? const {};
  }

  Future<bool> consumePendingProRoute() async {
    return await _channel.invokeMethod<bool>('consumePendingProRoute') ?? false;
  }

  Future<bool> consumePendingVaultRoute() async {
    return await _channel.invokeMethod<bool>('consumePendingVaultRoute') ?? false;
  }

  Future<Map<dynamic, dynamic>> vaultGetStatus() async {
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('vaultGetStatus');
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultSetupPin({
    required String pin,
    required String question,
    required String answer,
  }) async {
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultSetupPin',
      {'pin': pin, 'question': question, 'answer': answer},
    );
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultVerifyPin(String pin) async {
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
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'vaultResetWithSecurityAnswer',
      {'answer': answer, 'newPin': newPin},
    );
    return res ?? const {};
  }

  Future<Map<dynamic, dynamic>> vaultWipeAndReset({bool keepPin = false}) async {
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
    final res = await _channel.invokeMethod<List<dynamic>>('vaultPickAndHideMedia');
    return res?.whereType<Map<dynamic, dynamic>>().toList() ?? const [];
  }

  Future<int> vaultDeleteExternalUris(List<String> uris) async {
    return await _channel.invokeMethod<int>(
          'vaultDeleteExternalUris',
          {'uris': uris},
        ) ??
        0;
  }

  Future<void> setSecureScreen(bool secure) async {
    await _channel.invokeMethod<bool>('setSecureScreen', {'secure': secure});
  }

  Future<bool> openUpiPayment({
    required String upiId,
    required String payeeName,
    String amount = '',
    String note = 'YT Flow',
  }) async {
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
    return await _channel.invokeMethod<bool>('openEmailSupport', {
          'email': email,
          'subject': subject,
        }) ??
        false;
  }

  Future<String> getDeviceReferralCode() async {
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
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('playerPlay');
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> pauseMedia() async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('playerPause');
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> seekMedia(int positionMs) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'playerSeek',
      {'positionMs': positionMs},
    );
    return result ?? const {};
  }

  Future<Map<dynamic, dynamic>> setMediaSpeed(double speed) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'playerSetSpeed',
      {'speed': speed},
    );
    return result ?? const {};
  }

  Future<void> disposeMedia() async {
    await _channel.invokeMethod<bool>('playerDispose');
  }

  Future<double> getMediaVolume() async {
    return (await _channel.invokeMethod<num>('playerGetVolume'))?.toDouble() ??
        0.5;
  }

  Future<double> setMediaVolume(double volume) async {
    return (await _channel.invokeMethod<num>(
          'playerSetVolume',
          {'volume': volume},
        ))?.toDouble() ??
        volume;
  }

  Future<void> setWindowBrightness(double brightness) async {
    await _channel.invokeMethod<bool>(
      'playerSetBrightness',
      {'brightness': brightness},
    );
  }

  Future<Uint8List?> getMediaArtwork(String uri) async {
    return await _channel.invokeMethod<Uint8List>('getMediaArtwork', {'uri': uri});
  }

  Future<Uint8List?> readMediaBytes(String uri) async {
    return await _channel.invokeMethod<Uint8List>('readMediaBytes', {'uri': uri});
  }
}
