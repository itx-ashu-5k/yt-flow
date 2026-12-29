import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Dual theme style options: YT Flow classic Black & White (Default) or NewPipe Red.
enum AppThemeStyle {
  blackWhite('black_white', 'Black & White (Default)', 'Minimal high-contrast monochrome UI'),
  newPipeRed('newpipe_red', 'NewPipe Red', 'Classic crimson NewPipe header & accents');

  final String key;
  final String label;
  final String subtitle;

  const AppThemeStyle(this.key, this.label, this.subtitle);

  static AppThemeStyle fromKey(String? key) {
    return AppThemeStyle.values.firstWhere(
      (e) => e.key == key,
      orElse: () => AppThemeStyle.blackWhite,
    );
  }
}

/// Font family options (zero extra bundled assets, native OS font families).
enum AppFontOption {
  inter('inter', 'Inter Clean', 'Modern crisp sans-serif (Default)'),
  casual('casual', 'NewPipe Casual', 'Playful handwritten/comic style'),
  system('system', 'System Default', 'Follow device system font'),
  condensed('condensed', 'Condensed Compact', 'Fit more title text per row'),
  serif('serif', 'Editorial Serif', 'Classic book-style serif'),
  monospace('monospace', 'Studio Mono', 'Fixed-width creator typography');

  final String key;
  final String label;
  final String subtitle;

  const AppFontOption(this.key, this.label, this.subtitle);

  static AppFontOption fromKey(String? key) {
    return AppFontOption.values.firstWhere(
      (e) => e.key == key,
      orElse: () => AppFontOption.inter,
    );
  }

  String? resolveFontFamily() {
    final isWin = !kIsWeb && Platform.isWindows;
    return switch (this) {
      AppFontOption.inter => 'Inter',
      AppFontOption.system => null,
      AppFontOption.casual => isWin ? 'Segoe Print' : 'casual',
      AppFontOption.condensed => isWin ? 'Arial Narrow' : 'sans-serif-condensed',
      AppFontOption.serif => isWin ? 'Georgia' : 'serif',
      AppFontOption.monospace => isWin ? 'Consolas' : 'monospace',
    };
  }
}

/// Storage destination preference for saved media files.
enum DownloadLocationOption {
  downloads(
    'downloads',
    'YT Flow Folder (Internal Storage)',
    'Download/YT Flow/Video, Music & Images',
  ),
  mediaLibrary(
    'media_library',
    'Movies, Music & Pictures Folders',
    'Visible directly in system Gallery & Music folders',
  ),
  appPrivate(
    'app_private',
    'App Private Folder',
    'Isolated inside YT Flow internal folder',
  );

  final String key;
  final String label;
  final String subtitle;

  const DownloadLocationOption(this.key, this.label, this.subtitle);

  static DownloadLocationOption fromKey(String? key) {
    return DownloadLocationOption.values.firstWhere(
      (e) => e.key == key,
      orElse: () => DownloadLocationOption.downloads,
    );
  }
}

/// Persistent user configuration for YT Flow.
@immutable
class AppSettings {
  final ThemeMode themeMode;
  final int defaultVideoResolution;
  final String defaultVideoFormat;
  final String defaultAudioFormat;
  final int defaultAudioBitrateKbps;
  final DownloadLocationOption downloadLocation;
  final bool wifiOnly;
  final bool backgroundDownloads;
  final bool notificationsEnabled;
  final bool autoDetectClipboard;
  final int ignoredUpdateVersionCode;
  final String referralCode;
  final String referredByCode;
  final int maxConcurrentDownloads;
  final AppFontOption fontOption;
  final AppThemeStyle themeStyle;
  final String kioskRegion;

  static const List<({String code, String name})> supportedRegions = [
    (code: 'IN', name: 'India'),
    (code: 'US', name: 'United States'),
    (code: 'GB', name: 'United Kingdom'),
    (code: 'CA', name: 'Canada'),
    (code: 'AU', name: 'Australia'),
    (code: 'JP', name: 'Japan'),
  ];

  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.defaultVideoResolution = 720,
    this.defaultVideoFormat = 'MP4',
    this.defaultAudioFormat = 'MP3',
    this.defaultAudioBitrateKbps = 192,
    this.downloadLocation = DownloadLocationOption.downloads,
    this.wifiOnly = false,
    this.backgroundDownloads = true,
    this.notificationsEnabled = true,
    this.autoDetectClipboard = true,
    this.ignoredUpdateVersionCode = 0,
    this.referralCode = '',
    this.referredByCode = '',
    this.maxConcurrentDownloads = 3,
    this.fontOption = AppFontOption.inter,
    this.themeStyle = AppThemeStyle.blackWhite,
    this.kioskRegion = 'IN',
  });

  String get regionLabel {
    for (final r in supportedRegions) {
      if (r.code == kioskRegion) return '${r.code} • ${r.name}';
    }
    return kioskRegion;
  }

  String get concurrentDownloadsLabel => maxConcurrentDownloads <= 0
      ? 'Unlimited (All at once)'
      : '$maxConcurrentDownloads ${maxConcurrentDownloads == 1 ? 'file' : 'files'} at once';

  AppSettings copyWith({
    ThemeMode? themeMode,
    int? defaultVideoResolution,
    String? defaultVideoFormat,
    String? defaultAudioFormat,
    int? defaultAudioBitrateKbps,
    DownloadLocationOption? downloadLocation,
    bool? wifiOnly,
    bool? backgroundDownloads,
    bool? notificationsEnabled,
    bool? autoDetectClipboard,
    int? ignoredUpdateVersionCode,
    String? referralCode,
    String? referredByCode,
    int? maxConcurrentDownloads,
    AppFontOption? fontOption,
    AppThemeStyle? themeStyle,
    String? kioskRegion,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      defaultVideoResolution: defaultVideoResolution ?? this.defaultVideoResolution,
      defaultVideoFormat: defaultVideoFormat ?? this.defaultVideoFormat,
      defaultAudioFormat: defaultAudioFormat ?? this.defaultAudioFormat,
      defaultAudioBitrateKbps: defaultAudioBitrateKbps ?? this.defaultAudioBitrateKbps,
      downloadLocation: downloadLocation ?? this.downloadLocation,
      wifiOnly: wifiOnly ?? this.wifiOnly,
      backgroundDownloads: backgroundDownloads ?? this.backgroundDownloads,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      autoDetectClipboard: autoDetectClipboard ?? this.autoDetectClipboard,
      ignoredUpdateVersionCode:
          ignoredUpdateVersionCode ?? this.ignoredUpdateVersionCode,
      referralCode: referralCode ?? this.referralCode,
      referredByCode: referredByCode ?? this.referredByCode,
      maxConcurrentDownloads:
          maxConcurrentDownloads ?? this.maxConcurrentDownloads,
      fontOption: fontOption ?? this.fontOption,
      themeStyle: themeStyle ?? this.themeStyle,
      kioskRegion: kioskRegion ?? this.kioskRegion,
    );
  }
}
