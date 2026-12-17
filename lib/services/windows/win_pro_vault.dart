import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/constants/app_constants.dart';
import 'win_crypto.dart';
import 'win_storage.dart';

/// Windows-native Pro License verifier (ECDSA P-256) & PIN-locked Private Vault manager.
class WinProVault {
  WinProVault._();

  static const int maxFailedAttempts = 5;
  static const int lockoutDurationMs = 30000;
  static final RegExp _tokenRegex =
      RegExp(r'YTF1\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{20,}');

  static Future<File> _configFile(String name) async {
    final appDir = await WinStorage.getAppDataDir();
    return File(p.join(appDir.path, name));
  }

  static Future<Map<String, dynamic>> _readEncryptedMap(String name) async {
    final f = await _configFile(name);
    if (!await f.exists()) return {};
    try {
      final raw = await f.readAsString();
      final decoded = WinCrypto.unprotectSecret(raw.trim());
      if (decoded == null || decoded.isEmpty) return {};
      final map = jsonDecode(decoded);
      if (map is Map<String, dynamic>) return map;
      if (map is Map) return map.cast<String, dynamic>();
    } catch (_) {}
    return {};
  }

  static Future<void> _writeEncryptedMap(
    String name,
    Map<String, dynamic> map,
  ) async {
    final f = await _configFile(name);
    final encoded = WinCrypto.protectSecret(jsonEncode(map));
    await f.writeAsString(encoded, flush: true);
  }

  static Future<String> getDeviceReferralCode() async {
    final cfg = await _readEncryptedMap('win_device.dat');
    final existing = AppConstants.normalizeReferralCode(
      '${cfg['deviceCode'] ?? ''}',
    );
    if (existing.isNotEmpty) return existing;

    String seedSource = '';
    if (Platform.isWindows) {
      try {
        final res = await Process.run('reg', [
          'query',
          r'HKLM\SOFTWARE\Microsoft\Cryptography',
          '/v',
          'MachineGuid',
        ]).timeout(const Duration(seconds: 3));
        if (res.exitCode == 0) {
          seedSource = '${res.stdout}';
        }
      } catch (_) {}
    }
    if (seedSource.trim().isEmpty) {
      seedSource =
          '${Platform.localHostname}|${Platform.environment['USERNAME'] ?? 'user'}|${base64Encode(WinCrypto.randomBytes(8))}';
    }
    final hash = WinCrypto.sha256(utf8.encode('ytflow_win_device:$seedSource'));
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final buf = StringBuffer('YTF-');
    for (int i = 0; i < 8; i++) {
      buf.write(alphabet[hash[i] % alphabet.length]);
    }
    final code = buf.toString();
    await _writeEncryptedMap('win_device.dat', {'deviceCode': code});
    return code;
  }

  static Future<Map<String, dynamic>> getProStatus() async {
    final store = await _readEncryptedMap('win_pro.dat');
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final prevMax = (store['maxSeenSec'] as num?)?.toInt() ?? 0;
    final maxSeenSec = nowSec > prevMax ? nowSec : prevMax;
    if (maxSeenSec > prevMax && store.isNotEmpty) {
      store['maxSeenSec'] = maxSeenSec;
      await _writeEncryptedMap('win_pro.dat', store);
    }

    final rawToken = '${store['token'] ?? ''}';
    if (rawToken.isEmpty) {
      return _freeStatus();
    }
    try {
      final parsed = _verifyAndParseToken(rawToken);
      final dev = await getDeviceReferralCode();
      if (parsed.deviceCode != dev) return _freeStatus();
      final expired = parsed.planCode != 'l' &&
          parsed.expiresAtEpochSec > 0 &&
          maxSeenSec > parsed.expiresAtEpochSec;
      return {
        'isPro': !expired,
        'isExpired': expired,
        'planCode': parsed.planCode,
        'planLabel': _planLabel(parsed.planCode),
        'expiresAtMs': parsed.expiresAtEpochSec == 0
            ? 0
            : parsed.expiresAtEpochSec * 1000,
        'keyId': parsed.keyId,
        'deviceCode': parsed.deviceCode,
      };
    } catch (_) {
      return _freeStatus();
    }
  }

  static Future<Map<String, dynamic>> activateProKey(String rawKey) async {
    final trimmed = _tokenRegex.firstMatch(rawKey)?.group(0) ?? rawKey.trim();
    final parsed = _verifyAndParseToken(trimmed);
    final dev = await getDeviceReferralCode();
    if (parsed.deviceCode != dev) {
      throw StateError(
        'This Pro key is locked to ${parsed.deviceCode} and cannot activate on this PC ($dev).',
      );
    }
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (parsed.planCode != 'l' &&
        parsed.expiresAtEpochSec > 0 &&
        nowSec > parsed.expiresAtEpochSec) {
      throw StateError('This Pro license key has expired.');
    }
    await _writeEncryptedMap('win_pro.dat', {
      'token': trimmed,
      'maxSeenSec': nowSec,
    });
    return getProStatus();
  }

  static Future<Map<String, dynamic>> clearProKey() async {
    final f = await _configFile('win_pro.dat');
    if (await f.exists()) {
      await f.delete();
    }
    return _freeStatus();
  }

  static Map<String, dynamic> _freeStatus() => const {
        'isPro': false,
        'isExpired': false,
        'planCode': '',
        'planLabel': 'Free Plan',
        'expiresAtMs': 0,
        'keyId': '',
        'deviceCode': '',
      };

  static String _planLabel(String code) => switch (code) {
        'm' => 'Monthly Pro',
        'y' => 'Yearly Pro',
        'l' => 'Lifetime Pro',
        _ => 'YT Flow Pro',
      };

  static _ParsedToken _verifyAndParseToken(String rawKey) {
    final parts = rawKey.split('.');
    if (parts.length != 3 ||
        parts[0] != 'YTF1' ||
        parts[1].isEmpty ||
        parts[2].isEmpty) {
      throw const FormatException('Invalid license key format.');
    }
    final sigBytes = base64Url.decode(_padBase64(parts[2]));
    final msgBytes = ascii.encode('YTF1.${parts[1]}');
    final valid = WinCrypto.verifyEcdsaP256Spki(
      spkiPublicKeyBase64: WinCrypto.proPublicSpkiB64,
      messageBytes: msgBytes,
      derSignature: sigBytes,
    );
    if (!valid) {
      throw StateError('License key signature verification failed.');
    }
    final payloadBytes = base64Url.decode(_padBase64(parts[1]));
    final jsonMap = jsonDecode(utf8.decode(payloadBytes)) as Map<String, dynamic>;
    final plan = '${jsonMap['p'] ?? ''}'.trim();
    if (plan != 'm' && plan != 'y' && plan != 'l') {
      throw const FormatException('Unknown Pro plan code in license key.');
    }
    final expSec = (jsonMap['e'] as num?)?.toInt() ?? -1;
    final issuedSec = (jsonMap['i'] as num?)?.toInt() ?? 0;
    final keyId = '${jsonMap['id'] ?? ''}'.trim();
    final deviceCode = AppConstants.normalizeReferralCode('${jsonMap['d'] ?? ''}');
    if (expSec < 0 || (plan != 'l' && expSec == 0)) {
      throw const FormatException('Invalid license expiry timestamp.');
    }
    if (deviceCode.isEmpty) {
      throw const FormatException('Missing Device Lock ID in key.');
    }
    return _ParsedToken(plan, expSec, issuedSec, keyId, deviceCode);
  }

  static String _padBase64(String input) {
    final rem = input.length % 4;
    if (rem == 0) return input;
    return input.padRight(input.length + (4 - rem), '=');
  }

  // ---- Private Vault ----

  static String _normalizeSecurityAnswer(String raw) =>
      raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static bool _isValidPin(String pin) => RegExp(r'^\d{4}$').hasMatch(pin);

  static Future<Map<String, dynamic>> vaultGetStatus() async {
    final cfg = await _readEncryptedMap('win_vault.dat');
    final hasPin = '${cfg['pinHash'] ?? ''}'.isNotEmpty &&
        '${cfg['pinSalt'] ?? ''}'.isNotEmpty;
    final hasQuestion = '${cfg['question'] ?? ''}'.trim().isNotEmpty &&
        '${cfg['answerHash'] ?? ''}'.isNotEmpty;
    final failed = (cfg['failedAttempts'] as num?)?.toInt() ?? 0;
    final lockUntil = (cfg['lockoutUntilMs'] as num?)?.toInt() ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    final remaining = lockUntil > now ? lockUntil - now : 0;
    return {
      'hasPin': hasPin,
      'hasSecurityQuestion': hasQuestion,
      'securityQuestion': hasQuestion ? '${cfg['question']}' : '',
      'failedAttempts': failed,
      'lockoutRemainingMs': remaining,
      'remainingAttempts': (maxFailedAttempts - failed).clamp(0, maxFailedAttempts),
    };
  }

  static Future<Map<String, dynamic>> vaultSetupPin({
    required String pin,
    required String question,
    required String answer,
  }) async {
    if (!_isValidPin(pin)) {
      return {'ok': false, 'error': 'Enter a 4-digit PIN (0-9 only).'};
    }
    if (question.trim().isEmpty || _normalizeSecurityAnswer(answer).isEmpty) {
      return {
        'ok': false,
        'error': 'Please enter a Security Question and Answer.',
      };
    }
    final pinSalt = WinCrypto.randomBytes(16);
    final pinHash = WinCrypto.pbkdf2HmacSha256(password: pin, salt: pinSalt);
    final ansSalt = WinCrypto.randomBytes(16);
    final ansHash = WinCrypto.pbkdf2HmacSha256(
      password: _normalizeSecurityAnswer(answer),
      salt: ansSalt,
    );
    await _writeEncryptedMap('win_vault.dat', {
      'pinSalt': base64Encode(pinSalt),
      'pinHash': base64Encode(pinHash),
      'question': question.trim(),
      'answerSalt': base64Encode(ansSalt),
      'answerHash': base64Encode(ansHash),
      'failedAttempts': 0,
      'lockoutUntilMs': 0,
    });
    return {'ok': true, ...await vaultGetStatus()};
  }

  static Future<Map<String, dynamic>> vaultVerifyPin(String pin) async {
    final cfg = await _readEncryptedMap('win_vault.dat');
    final now = DateTime.now().millisecondsSinceEpoch;
    final lockUntil = (cfg['lockoutUntilMs'] as num?)?.toInt() ?? 0;
    if (lockUntil > now) {
      final secs = ((lockUntil - now) / 1000).ceil();
      return {
        'ok': false,
        'error': 'Too many wrong attempts. Try again in ${secs}s.',
        'lockoutRemainingMs': lockUntil - now,
      };
    }

    final valid = _verifyHashed(
      pin,
      '${cfg['pinSalt'] ?? ''}',
      '${cfg['pinHash'] ?? ''}',
    );
    if (valid) {
      cfg['failedAttempts'] = 0;
      cfg['lockoutUntilMs'] = 0;
      await _writeEncryptedMap('win_vault.dat', cfg);
      return {'ok': true};
    }

    final nextFailed = ((cfg['failedAttempts'] as num?)?.toInt() ?? 0) + 1;
    if (nextFailed >= maxFailedAttempts) {
      cfg['failedAttempts'] = 0;
      cfg['lockoutUntilMs'] = now + lockoutDurationMs;
      await _writeEncryptedMap('win_vault.dat', cfg);
      return {
        'ok': false,
        'error': 'Too many wrong PINs. Locked for 30 seconds.',
        'lockoutRemainingMs': lockoutDurationMs,
        'remainingAttempts': 0,
      };
    }
    cfg['failedAttempts'] = nextFailed;
    await _writeEncryptedMap('win_vault.dat', cfg);
    final rem = maxFailedAttempts - nextFailed;
    return {
      'ok': false,
      'error': 'Incorrect 4-digit PIN ($rem attempt${rem == 1 ? '' : 's'} left).',
      'remainingAttempts': rem,
    };
  }

  static Future<Map<String, dynamic>> vaultChangePin({
    required String oldPin,
    required String newPin,
  }) async {
    if (!_isValidPin(newPin)) {
      return {'ok': false, 'error': 'New PIN must be exactly 4 digits.'};
    }
    final check = await vaultVerifyPin(oldPin);
    if (check['ok'] != true) return check;
    final cfg = await _readEncryptedMap('win_vault.dat');
    final salt = WinCrypto.randomBytes(16);
    final hash = WinCrypto.pbkdf2HmacSha256(password: newPin, salt: salt);
    cfg['pinSalt'] = base64Encode(salt);
    cfg['pinHash'] = base64Encode(hash);
    cfg['failedAttempts'] = 0;
    cfg['lockoutUntilMs'] = 0;
    await _writeEncryptedMap('win_vault.dat', cfg);
    return {'ok': true};
  }

  static Future<Map<String, dynamic>> vaultUpdateSecurityQuestion({
    required String pin,
    required String question,
    required String answer,
  }) async {
    if (question.trim().isEmpty || _normalizeSecurityAnswer(answer).isEmpty) {
      return {'ok': false, 'error': 'Question and answer cannot be empty.'};
    }
    final check = await vaultVerifyPin(pin);
    if (check['ok'] != true) return check;
    final cfg = await _readEncryptedMap('win_vault.dat');
    final ansSalt = WinCrypto.randomBytes(16);
    final ansHash = WinCrypto.pbkdf2HmacSha256(
      password: _normalizeSecurityAnswer(answer),
      salt: ansSalt,
    );
    cfg['question'] = question.trim();
    cfg['answerSalt'] = base64Encode(ansSalt);
    cfg['answerHash'] = base64Encode(ansHash);
    await _writeEncryptedMap('win_vault.dat', cfg);
    return {'ok': true, ...await vaultGetStatus()};
  }

  static Future<Map<String, dynamic>> vaultResetWithSecurityAnswer({
    required String answer,
    required String newPin,
  }) async {
    if (!_isValidPin(newPin)) {
      return {'ok': false, 'error': 'New PIN must be exactly 4 digits.'};
    }
    final cfg = await _readEncryptedMap('win_vault.dat');
    final ok = _verifyHashed(
      _normalizeSecurityAnswer(answer),
      '${cfg['answerSalt'] ?? ''}',
      '${cfg['answerHash'] ?? ''}',
    );
    if (!ok) {
      return {'ok': false, 'error': 'Security answer does not match.'};
    }
    final pinSalt = WinCrypto.randomBytes(16);
    final pinHash = WinCrypto.pbkdf2HmacSha256(password: newPin, salt: pinSalt);
    cfg['pinSalt'] = base64Encode(pinSalt);
    cfg['pinHash'] = base64Encode(pinHash);
    cfg['failedAttempts'] = 0;
    cfg['lockoutUntilMs'] = 0;
    await _writeEncryptedMap('win_vault.dat', cfg);
    return {'ok': true};
  }

  static Future<Map<String, dynamic>> vaultWipeAndReset({
    bool keepPin = false,
  }) async {
    final vaultDir = await WinStorage.getVaultRootDir();
    if (await vaultDir.exists()) {
      await for (final entity in vaultDir.list(recursive: true)) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }
    if (!keepPin) {
      final f = await _configFile('win_vault.dat');
      if (await f.exists()) {
        await f.delete();
      }
    }
    return {'ok': true};
  }

  static Future<Map<String, dynamic>> vaultMoveToPublic({
    required String uri,
    required String title,
    required String format,
    required String mediaKind,
  }) async {
    final src = File(uri);
    if (!await src.exists()) {
      return {'ok': false, 'error': 'Private file no longer exists on disk.'};
    }
    final saved = await WinStorage.saveCompletedFile(
      sourceFile: src,
      title: title,
      extension: format,
      mediaKind: mediaKind,
      locationMode: 'downloads',
    );
    return {
      'ok': true,
      'savedUri': saved.path,
      'displayPath': saved.path,
      'fileSize': await saved.length(),
    };
  }

  static Future<Map<String, dynamic>> vaultMoveToPrivate({
    required String uri,
    required String format,
    required String mediaKind,
  }) async {
    final src = File(uri);
    if (!await src.exists()) {
      return {'ok': false, 'error': 'Media file could not be found.'};
    }
    final baseName = p.basenameWithoutExtension(src.path);
    final ext = format.isNotEmpty
        ? format.toLowerCase()
        : p.extension(src.path).replaceAll('.', '');
    final saved = await WinStorage.saveCompletedFile(
      sourceFile: src,
      title: baseName,
      extension: ext.isEmpty ? 'mp4' : ext,
      mediaKind: mediaKind,
      locationMode: 'private_vault',
    );
    return {
      'ok': true,
      'savedUri': saved.path,
      'displayPath': 'Private Folder',
      'fileSize': await saved.length(),
    };
  }

  static Future<List<Map<String, dynamic>>> vaultPickAndHideMedia() async {
    final paths = await WinStorage.pickMediaFiles();
    if (paths.isEmpty) return const [];
    final results = <Map<String, dynamic>>[];
    for (final path in paths) {
      final src = File(path);
      if (!await src.exists()) continue;
      final ext = p.extension(path).toLowerCase().replaceAll('.', '');
      final mediaKind = _kindFromExt(ext);
      final format = ext.toUpperCase().isEmpty ? 'MP4' : ext.toUpperCase();
      final moved = await vaultMoveToPrivate(
        uri: path,
        format: format,
        mediaKind: mediaKind,
      );
      if (moved['ok'] == true) {
        results.add({
          'title': p.basenameWithoutExtension(path),
          'mediaKind': mediaKind,
          'format': format,
          'mimeType': _mimeFromExt(ext, mediaKind),
          'savedUri': moved['savedUri'],
          'displayPath': 'Private Folder',
          'fileSize': moved['fileSize'],
        });
      }
    }
    return results;
  }

  static String _kindFromExt(String ext) {
    return switch (ext) {
      'mp3' || 'm4a' || 'opus' || 'wav' || 'aac' || 'ogg' || 'flac' => 'audio',
      'jpg' || 'jpeg' || 'png' || 'webp' => 'image',
      _ => 'video',
    };
  }

  static String _mimeFromExt(String ext, String kind) {
    return switch (ext) {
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

  static bool _verifyHashed(String secret, String saltB64, String hashB64) {
    if (saltB64.isEmpty || hashB64.isEmpty) return false;
    try {
      final salt = base64Decode(saltB64);
      final expected = base64Decode(hashB64);
      final candidate =
          WinCrypto.pbkdf2HmacSha256(password: secret, salt: salt);
      return WinCrypto.constantTimeEquals(expected, candidate);
    } catch (_) {
      return false;
    }
  }
}

class _ParsedToken {
  final String planCode;
  final int expiresAtEpochSec;
  final int issuedAtEpochSec;
  final String keyId;
  final String deviceCode;

  const _ParsedToken(
    this.planCode,
    this.expiresAtEpochSec,
    this.issuedAtEpochSec,
    this.keyId,
    this.deviceCode,
  );
}
