import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'settings_provider.dart';

/// Persistent local search & link history shown under the YouTube-style top search bar.
class SearchHistoryNotifier extends Notifier<List<String>> {
  static const _kSearchHistory = 'ytf_search_history_v1';
  static const int maxEntries = 18;

  SharedPreferences get _prefs => ref.read(sharedPreferencesProvider);

  @override
  List<String> build() {
    final raw = _prefs.getString(_kSearchHistory);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .take(maxEntries)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> addEntry(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final next = [
      trimmed,
      ...state.where((e) => e.toLowerCase() != trimmed.toLowerCase()),
    ].take(maxEntries).toList();
    state = next;
    await _prefs.setString(_kSearchHistory, jsonEncode(next));
  }

  Future<void> removeEntry(String query) async {
    final next = state.where((e) => e != query).toList();
    state = next;
    await _prefs.setString(_kSearchHistory, jsonEncode(next));
  }

  Future<void> clearAll() async {
    state = const [];
    await _prefs.remove(_kSearchHistory);
  }
}

final searchHistoryProvider =
    NotifierProvider<SearchHistoryNotifier, List<String>>(
  SearchHistoryNotifier.new,
);
