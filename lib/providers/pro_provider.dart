import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/pro_status.dart';
import '../services/native_bridge.dart';

/// Holds active YT Flow Pro license verification status.
class ProNotifier extends Notifier<ProStatus> {
  @override
  ProStatus build() {
    Future.microtask(refresh);
    return const ProStatus();
  }

  Future<void> refresh() async {
    try {
      final map = await NativeBridge.instance.getProStatus();
      if (map.isNotEmpty) {
        state = ProStatus.fromMap(map);
      }
    } catch (_) {
      // Ignore in widget tests where MethodChannel is unmounted
    }
  }

  Future<ProStatus> activateKey(String rawKey) async {
    final map = await NativeBridge.instance.activateProKey(rawKey);
    final updated = ProStatus.fromMap(map);
    state = updated;
    return updated;
  }

  Future<void> clearKey() async {
    try {
      final map = await NativeBridge.instance.clearProKey();
      state = map.isEmpty ? const ProStatus() : ProStatus.fromMap(map);
    } catch (_) {
      state = const ProStatus();
    }
  }
}

final proProvider = NotifierProvider<ProNotifier, ProStatus>(ProNotifier.new);
