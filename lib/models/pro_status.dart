import 'package:material_ui/material_ui.dart';

/// Cryptographically verified YT Flow Pro license state.
@immutable
class ProStatus {
  final bool isPro;
  final bool isExpired;
  final String planCode;
  final String planLabel;
  final int expiresAtMs;
  final String keyId;
  final String deviceCode;

  const ProStatus({
    this.isPro = false,
    this.isExpired = false,
    this.planCode = '',
    this.planLabel = 'Free',
    this.expiresAtMs = 0,
    this.keyId = '',
    this.deviceCode = '',
  });

  bool get isLifetime => isPro && (planCode == 'l' || expiresAtMs == 0);

  factory ProStatus.fromMap(Map<dynamic, dynamic> map) {
    return ProStatus(
      isPro: map['isPro'] == true,
      isExpired: map['isExpired'] == true,
      planCode: (map['planCode'] as String?) ?? '',
      planLabel: (map['planLabel'] as String?) ?? 'Free',
      expiresAtMs: (map['expiresAtMs'] as num?)?.toInt() ?? 0,
      keyId: (map['keyId'] as String?) ?? '',
      deviceCode: (map['deviceCode'] as String?) ?? '',
    );
  }
}
