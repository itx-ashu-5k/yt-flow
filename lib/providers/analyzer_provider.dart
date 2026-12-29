import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/formatters.dart';
import '../models/media_analysis.dart';
import '../services/native_bridge.dart';
import 'search_history_provider.dart';
import 'settings_provider.dart';

/// State for URL analysis, playlist extraction, live NewPipe Kiosk feeds, and search.
class AnalyzerState {
  final bool isLoading;
  final String inputText;
  final AnalyzedVideo? activeVideo;
  final AnalyzedPlaylist? activePlaylist;
  final List<MediaListEntry> searchResults;
  final String? searchQuery;
  final String activeKioskId;
  final String activeKioskTitle;
  final List<MediaListEntry> kioskResults;
  final bool isKioskLoading;
  final String? kioskError;
  final String? errorMessage;
  final String? clipboardCandidate;
  final String? dismissedClipboardUrl;

  const AnalyzerState({
    this.isLoading = false,
    this.inputText = '',
    this.activeVideo,
    this.activePlaylist,
    this.searchResults = const [],
    this.searchQuery,
    this.activeKioskId = 'home',
    this.activeKioskTitle = 'Home',
    this.kioskResults = const [],
    this.isKioskLoading = false,
    this.kioskError,
    this.errorMessage,
    this.clipboardCandidate,
    this.dismissedClipboardUrl,
  });

  AnalyzerState copyWith({
    bool? isLoading,
    String? inputText,
    AnalyzedVideo? activeVideo,
    bool clearVideo = false,
    AnalyzedPlaylist? activePlaylist,
    bool clearPlaylist = false,
    List<MediaListEntry>? searchResults,
    String? searchQuery,
    bool clearSearch = false,
    String? activeKioskId,
    String? activeKioskTitle,
    List<MediaListEntry>? kioskResults,
    bool? isKioskLoading,
    String? kioskError,
    bool clearKioskError = false,
    String? errorMessage,
    bool clearError = false,
    String? clipboardCandidate,
    bool clearClipboardCandidate = false,
    String? dismissedClipboardUrl,
  }) {
    return AnalyzerState(
      isLoading: isLoading ?? this.isLoading,
      inputText: inputText ?? this.inputText,
      activeVideo: clearVideo ? null : (activeVideo ?? this.activeVideo),
      activePlaylist: clearPlaylist ? null : (activePlaylist ?? this.activePlaylist),
      searchResults: clearSearch ? const [] : (searchResults ?? this.searchResults),
      searchQuery: clearSearch ? null : (searchQuery ?? this.searchQuery),
      activeKioskId: activeKioskId ?? this.activeKioskId,
      activeKioskTitle: activeKioskTitle ?? this.activeKioskTitle,
      kioskResults: kioskResults ?? this.kioskResults,
      isKioskLoading: isKioskLoading ?? this.isKioskLoading,
      kioskError: clearKioskError ? null : (kioskError ?? this.kioskError),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      clipboardCandidate: clearClipboardCandidate
          ? null
          : (clipboardCandidate ?? this.clipboardCandidate),
      dismissedClipboardUrl: dismissedClipboardUrl ?? this.dismissedClipboardUrl,
    );
  }
}

class AnalyzerNotifier extends Notifier<AnalyzerState> {
  @override
  AnalyzerState build() => const AnalyzerState();

  void setInputText(String text) {
    state = state.copyWith(inputText: text, clearError: true);
  }

  void setClipboardCandidate(String? url) {
    if (url == null || url.isEmpty || url == state.dismissedClipboardUrl) {
      return;
    }
    state = state.copyWith(clipboardCandidate: url);
  }

  void dismissClipboardCandidate() {
    state = state.copyWith(
      dismissedClipboardUrl: state.clipboardCandidate,
      clearClipboardCandidate: true,
    );
  }

  void clearPlaylist() {
    state = state.copyWith(clearPlaylist: true);
  }

  /// Resets active search results, analyzed video, query text, and errors back
  /// to the clean active NewPipe Kiosk feed.
  void resetToHome() {
    state = AnalyzerState(
      activeKioskId: state.activeKioskId,
      activeKioskTitle: state.activeKioskTitle,
      kioskResults: state.kioskResults,
      clipboardCandidate: state.clipboardCandidate,
      dismissedClipboardUrl: state.dismissedClipboardUrl,
    );
  }

  static String kioskLabelFor(String kioskId) {
    return switch (kioskId.toLowerCase()) {
      'home' => 'Home',
      'gaming' => 'Gaming trends',
      'music' => 'Trending music',
      'movies' => 'Trending movies & shows',
      'podcasts' => 'Trending podcasts',
      'live' => 'Live',
      _ => 'Trending',
    };
  }

  Future<void> loadKioskFeed(
    String kioskId, {
    bool resetSearchAndVideo = true,
    String? regionOverride,
  }) async {
    final cleanId = kioskId.trim().toLowerCase().isEmpty ? 'home' : kioskId.trim().toLowerCase();
    final title = kioskLabelFor(cleanId);
    final fetchId = cleanId == 'home' ? 'trending' : cleanId;
    var activeRegion = regionOverride;
    if (activeRegion == null || activeRegion.isEmpty) {
      try {
        activeRegion = ref.read(settingsProvider).kioskRegion;
      } catch (_) {
        activeRegion = null;
      }
    }
    state = state.copyWith(
      activeKioskId: cleanId,
      activeKioskTitle: title,
      isKioskLoading: true,
      clearKioskError: true,
      clearError: true,
      clearSearch: resetSearchAndVideo,
      clearVideo: resetSearchAndVideo,
      clearPlaylist: resetSearchAndVideo,
    );
    try {
      final result = await NativeBridge.instance.getKioskFeed(
        fetchId,
        region: activeRegion,
      );
      final rawList = (result['results'] as List?) ?? const [];
      final entries = rawList
          .whereType<Map<dynamic, dynamic>>()
          .map(MediaListEntry.fromMap)
          .toList();
      state = state.copyWith(
        activeKioskTitle: cleanId == 'home' ? 'Home' : ((result['query'] as String?) ?? title),
        kioskResults: entries,
        isKioskLoading: false,
      );
    } catch (e) {
      state = state.copyWith(
        isKioskLoading: false,
        kioskError: Formatters.extractErrorMessage(
          e,
          'Could not load $title feed.',
        ),
      );
    }
  }

  Future<void> fetchTrending() => loadKioskFeed('trending');

  Future<void> analyze(String rawInput) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(
        errorMessage: 'Paste a YouTube, Instagram, or Facebook link — or enter a search query.',
      );
      return;
    }

    state = state.copyWith(
      isLoading: true,
      inputText: trimmed,
      clearError: true,
      clearPlaylist: true,
      clearClipboardCandidate: true,
    );

    // Save Search History cleanly across Android and Windows (NewPipe style).
    try {
      await ref.read(searchHistoryProvider.notifier).addEntry(trimmed);
    } catch (_) {
      // Ignore in widget tests without SharedPreferences override
    }

    try {
      final result = await NativeBridge.instance.analyzeInput(trimmed);
      final kind = result['kind'] as String?;

      if (kind == 'video') {
        final video = AnalyzedVideo.fromMap(result);
        state = state.copyWith(
          isLoading: false,
          activeVideo: video,
          clearSearch: true,
          clearPlaylist: true,
        );
      } else if (kind == 'playlist') {
        final playlist = AnalyzedPlaylist.fromMap(result);
        state = state.copyWith(
          isLoading: false,
          activePlaylist: playlist,
          clearSearch: true,
        );
      } else if (kind == 'search') {
        final rawList = (result['results'] as List?) ?? const [];
        final entries = rawList
            .whereType<Map<dynamic, dynamic>>()
            .map(MediaListEntry.fromMap)
            .toList();
        state = state.copyWith(
          isLoading: false,
          searchResults: entries,
          searchQuery: (result['query'] as String?) ?? trimmed,
        );
      } else {
        state = state.copyWith(
          isLoading: false,
          errorMessage: 'No downloadable streams found for this input.',
        );
      }
    } catch (e) {
      final msg = Formatters.extractErrorMessage(
        e,
        'Failed to analyze link. Check your network and try again.',
      );
      state = state.copyWith(
        isLoading: false,
        errorMessage: msg,
      );
    }
  }
}

final analyzerProvider = NotifierProvider<AnalyzerNotifier, AnalyzerState>(
  AnalyzerNotifier.new,
);
