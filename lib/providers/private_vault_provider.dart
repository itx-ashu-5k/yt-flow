import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/native_bridge.dart';

/// Current native security state of YT Flow's PIN-locked Private Folder.
@immutable
class PrivateVaultStatus {
  final bool hasPin;
  final bool hasSecurityQuestion;
  final String securityQuestion;
  final bool canUseDeviceLock;
  final int failedAttempts;
  final int lockoutRemainingMs;
  final int maxAttempts;

  const PrivateVaultStatus({
    this.hasPin = false,
    this.hasSecurityQuestion = false,
    this.securityQuestion = '',
    this.canUseDeviceLock = false,
    this.failedAttempts = 0,
    this.lockoutRemainingMs = 0,
    this.maxAttempts = 5,
  });

  factory PrivateVaultStatus.fromMap(Map<dynamic, dynamic> map) {
    return PrivateVaultStatus(
      hasPin: map['hasPin'] == true,
      hasSecurityQuestion: map['hasSecurityQuestion'] == true,
      securityQuestion: (map['securityQuestion'] as String?) ?? '',
      canUseDeviceLock: map['canUseDeviceLock'] == true,
      failedAttempts: (map['failedAttempts'] as num?)?.toInt() ?? 0,
      lockoutRemainingMs: (map['lockoutRemainingMs'] as num?)?.toInt() ?? 0,
      maxAttempts: (map['maxAttempts'] as num?)?.toInt() ?? 5,
    );
  }
}

class VaultActionResult {
  final bool ok;
  final String error;
  final int lockoutRemainingMs;
  final int remainingAttempts;

  const VaultActionResult({
    required this.ok,
    this.error = '',
    this.lockoutRemainingMs = 0,
    this.remainingAttempts = 5,
  });

  factory VaultActionResult.fromMap(Map<dynamic, dynamic> map) {
    return VaultActionResult(
      ok: map['ok'] == true,
      error: (map['error'] as String?) ?? '',
      lockoutRemainingMs: (map['lockoutRemainingMs'] as num?)?.toInt() ?? 0,
      remainingAttempts: (map['remainingAttempts'] as num?)?.toInt() ?? 5,
    );
  }
}

/// Manages Private Folder PIN setup, verification, change PIN, and 3-way reset flows.
class PrivateVaultNotifier extends Notifier<PrivateVaultStatus> {
  static bool isValidFourDigitPin(String pin) {
    return RegExp(r'^\d{4}$').hasMatch(pin);
  }

  @override
  PrivateVaultStatus build() {
    refresh();
    return const PrivateVaultStatus();
  }

  Future<PrivateVaultStatus> refresh() async {
    try {
      final raw = await NativeBridge.instance.vaultGetStatus();
      final next = PrivateVaultStatus.fromMap(raw);
      state = next;
      return next;
    } catch (_) {
      return state;
    }
  }

  Future<PrivateVaultStatus> setupPin({
    required String pin,
    required String question,
    required String answer,
  }) async {
    final raw = await NativeBridge.instance.vaultSetupPin(
      pin: pin,
      question: question,
      answer: answer,
    );
    final next = PrivateVaultStatus.fromMap(raw);
    state = next;
    return next;
  }

  Future<VaultActionResult> verifyPin(String pin) async {
    final raw = await NativeBridge.instance.vaultVerifyPin(pin);
    await refresh();
    return VaultActionResult.fromMap(raw);
  }

  Future<VaultActionResult> changePin({
    required String oldPin,
    required String newPin,
  }) async {
    final raw = await NativeBridge.instance.vaultChangePin(
      oldPin: oldPin,
      newPin: newPin,
    );
    await refresh();
    return VaultActionResult.fromMap(raw);
  }

  Future<VaultActionResult> updateSecurityQuestion({
    required String currentPin,
    required String question,
    required String answer,
  }) async {
    final raw = await NativeBridge.instance.vaultUpdateSecurityQuestion(
      pin: currentPin,
      question: question,
      answer: answer,
    );
    await refresh();
    return VaultActionResult.fromMap(raw);
  }

  Future<bool> verifyDeviceLock() async {
    return NativeBridge.instance.vaultVerifyDeviceLock();
  }

  Future<VaultActionResult> resetWithDeviceLock(String newPin) async {
    final raw = await NativeBridge.instance.vaultResetWithDeviceLock(newPin);
    await refresh();
    return VaultActionResult.fromMap(raw);
  }

  Future<VaultActionResult> resetWithSecurityAnswer({
    required String answer,
    required String newPin,
  }) async {
    final raw = await NativeBridge.instance.vaultResetWithSecurityAnswer(
      answer: answer,
      newPin: newPin,
    );
    await refresh();
    return VaultActionResult.fromMap(raw);
  }

  Future<void> wipeAndReset({bool keepPin = false}) async {
    final raw = await NativeBridge.instance.vaultWipeAndReset(keepPin: keepPin);
    final statusMap = raw['status'] as Map<dynamic, dynamic>?;
    if (statusMap != null) {
      state = PrivateVaultStatus.fromMap(statusMap);
    } else {
      await refresh();
    }
  }
}

final privateVaultProvider =
    NotifierProvider<PrivateVaultNotifier, PrivateVaultStatus>(
  PrivateVaultNotifier.new,
);
