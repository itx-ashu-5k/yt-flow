import 'dart:convert';

import '../core/constants/app_constants.dart';
import '../models/pro_status.dart';

/// Parsed unverified display metadata extracted from a YTF1 token payload.
class ProKeyPreview {
  final String token;
  final String planCode;
  final String planLabel;
  final String keyId;
  final int expiresAtSec;
  final String deviceCode;

  const ProKeyPreview({
    required this.token,
    required this.planCode,
    required this.planLabel,
    required this.keyId,
    required this.expiresAtSec,
    this.deviceCode = '',
  });

  bool get hasDeviceLock => deviceCode.isNotEmpty;

  bool matchesDevice(String currentDeviceCode) {
    final normalizedPhone = AppConstants.normalizeReferralCode(currentDeviceCode);
    if (deviceCode.isEmpty || normalizedPhone.isEmpty) return false;
    return deviceCode == normalizedPhone;
  }

  bool isExpiredAt(int nowMs) {
    if (planCode == 'l' || expiresAtSec == 0) return false;
    return expiresAtSec * 1000 < nowMs;
  }

  String get maskedToken {
    if (token.length <= 20) return token;
    return '${token.substring(0, 8)}...${token.substring(token.length - 10)}';
  }
}

/// Helper for detecting copied YT Flow Pro keys (`YTF1...`) from clipboard text.
class ProClipboardHelper {
  ProClipboardHelper._();

  static final RegExp _tokenRegex = RegExp(
    r'YTF1\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{20,}',
  );

  /// Extracts a valid-looking `YTF1.<payload>.<sig>` token from raw clipboard text,
  /// even when wrapped inside a multi-line Telegram or Email message.
  static String? extractProKey(String? clipboardText) {
    if (clipboardText == null || clipboardText.trim().isEmpty) return null;
    final match = _tokenRegex.firstMatch(clipboardText);
    return match?.group(0);
  }

  /// Decodes the base64url payload segment for UI preview only.
  /// Cryptographic signature verification always happens natively on activation.
  static ProKeyPreview? peekMetadata(String token) {
    final parts = token.split('.');
    if (parts.length != 3 || parts[0] != 'YTF1') return null;

    try {
      final padded = base64Url.normalize(parts[1]);
      final jsonStr = utf8.decode(base64Url.decode(padded));
      final map = jsonDecode(jsonStr);
      if (map is! Map<String, dynamic>) return null;

      final planCode = (map['p'] as String?)?.trim() ?? '';
      if (planCode != 'm' && planCode != 'y' && planCode != 'l') {
        return null;
      }

      final exp = (map['e'] as num?)?.toInt() ?? 0;
      final keyId = (map['id'] as String?)?.trim() ?? '';
      final deviceCode =
          AppConstants.normalizeReferralCode((map['d'] as String?) ?? '');

      return ProKeyPreview(
        token: token,
        planCode: planCode,
        planLabel: _labelForPlan(planCode),
        keyId: keyId,
        expiresAtSec: exp,
        deviceCode: deviceCode,
      );
    } catch (_) {
      return null;
    }
  }

  /// Returns an extracted `YTF1...` token when YT Flow should offer 1-tap activation,
  /// or `null` if no valid/applicable new key is present.
  static String? shouldPromptForClipboardKey(
    String? clipboardText,
    ProStatus currentPro,
    String? dismissedToken, {
    String currentDeviceCode = '',
    int? nowMs,
  }) {
    final token = extractProKey(clipboardText);
    if (token == null || token == dismissedToken) return null;

    final preview = peekMetadata(token);
    if (preview == null) return null;

    // Option 1 strict 1-device lock: skip unlocked/legacy keys or keys issued for another phone.
    if (!preview.hasDeviceLock) return null;
    final phoneCode = AppConstants.normalizeReferralCode(currentDeviceCode);
    if (phoneCode.isNotEmpty && !preview.matchesDevice(phoneCode)) {
      return null;
    }

    final effectiveNowMs = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if (preview.isExpiredAt(effectiveNowMs)) return null;

    if (currentPro.isPro) {
      // Never auto-prompt to replace an active Lifetime key.
      if (currentPro.isLifetime) return null;
      // Avoid prompting for the exact key ID already activated.
      if (preview.keyId.isNotEmpty && preview.keyId == currentPro.keyId) {
        return null;
      }
    }

    return token;
  }

  static String _labelForPlan(String planCode) {
    return switch (planCode) {
      'm' => 'Monthly Plan',
      'y' => 'Yearly Plan',
      'l' => 'Lifetime Plan',
      _ => 'Pro Plan',
    };
  }
}
