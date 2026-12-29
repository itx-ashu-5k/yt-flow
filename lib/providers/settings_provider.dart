import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants/app_constants.dart';
import '../models/app_settings.dart';
import '../services/native_bridge.dart';

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('SharedPreferences must be overridden in main()');
});

/// Manages persistent user preferences for YT Flow.
class SettingsNotifier extends Notifier<AppSettings> {
  static const _kThemeMode = 'ytf_theme_mode';
  static const _kDefaultVideoRes = 'ytf_default_video_res';
  static const _kDefaultVideoFmt = 'ytf_default_video_fmt';
  static const _kDefaultAudioFmt = 'ytf_default_audio_fmt';
  static const _kDefaultAudioBitrate = 'ytf_default_audio_bitrate';
  static const _kLocation = 'ytf_download_location';
  static const _kWifiOnly = 'ytf_wifi_only';
  static const _kBackground = 'ytf_background_downloads';
  static const _kNotifications = 'ytf_notifications_enabled';
  static const _kClipboardDetect = 'ytf_auto_detect_clipboard';
  static const _kIgnoredUpdateCode = 'ytf_ignored_update_code';
  static const _kReferralCode = 'ytf_referral_code';
  static const _kReferredByCode = 'ytf_referred_by_code';
  static const _kMaxConcurrent = 'ytf_max_concurrent_downloads';
  static const _kFontOption = 'ytf_font_option';
  static const _kThemeStyle = 'ytf_theme_style';
  static const _kKioskRegion = 'ytf_kiosk_region';

  static String generateRandomReferralCode() {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rng = Random.secure();
    final suffix = List.generate(
      8,
      (_) => alphabet[rng.nextInt(alphabet.length)],
    ).join();
    return 'YTF-$suffix';
  }

  SharedPreferences get _prefs => ref.read(sharedPreferencesProvider);

  @override
  AppSettings build() {
    final themeIdx = (_prefs.getInt(_kThemeMode) ?? ThemeMode.system.index)
        .clamp(0, ThemeMode.values.length - 1);

    final storedRef = AppConstants.normalizeReferralCode(
      _prefs.getString(_kReferralCode) ?? '',
    );
    final myRefCode = storedRef.isNotEmpty
        ? storedRef
        : generateRandomReferralCode();

    final loaded = AppSettings(
      themeMode: ThemeMode.values[themeIdx],
      defaultVideoResolution: _prefs.getInt(_kDefaultVideoRes) ?? 720,
      defaultVideoFormat: _prefs.getString(_kDefaultVideoFmt) ?? 'MP4',
      defaultAudioFormat: _prefs.getString(_kDefaultAudioFmt) ?? 'MP3',
      defaultAudioBitrateKbps: _prefs.getInt(_kDefaultAudioBitrate) ?? 192,
      downloadLocation: DownloadLocationOption.fromKey(_prefs.getString(_kLocation)),
      wifiOnly: _prefs.getBool(_kWifiOnly) ?? false,
      backgroundDownloads: _prefs.getBool(_kBackground) ?? true,
      notificationsEnabled: _prefs.getBool(_kNotifications) ?? true,
      autoDetectClipboard: _prefs.getBool(_kClipboardDetect) ?? true,
      ignoredUpdateVersionCode: _prefs.getInt(_kIgnoredUpdateCode) ?? 0,
      referralCode: myRefCode,
      referredByCode: AppConstants.normalizeReferralCode(
        _prefs.getString(_kReferredByCode) ?? '',
      ),
      maxConcurrentDownloads: _prefs.getInt(_kMaxConcurrent) ?? 3,
      fontOption: AppFontOption.fromKey(_prefs.getString(_kFontOption)),
      themeStyle: AppThemeStyle.fromKey(_prefs.getString(_kThemeStyle)),
      kioskRegion: _prefs.getString(_kKioskRegion) ?? 'IN',
    );
    Future.microtask(() async {
      if (storedRef.isEmpty) {
        await _prefs.setString(_kReferralCode, myRefCode);
      }
      await _syncDeviceReferralCode();
      await _syncServicePrefs(state);
    });
    return loaded;
  }

  Future<void> _syncDeviceReferralCode() async {
    try {
      final raw = await NativeBridge.instance.getDeviceReferralCode();
      final norm = AppConstants.normalizeReferralCode(raw);
      if (norm.isNotEmpty && norm != state.referralCode) {
        state = state.copyWith(referralCode: norm);
        await _prefs.setString(_kReferralCode, norm);
      }
    } catch (_) {
      // Ignore in widget tests without Android platform channel
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    await _prefs.setInt(_kThemeMode, mode.index);
  }

  Future<void> setDefaultVideoResolution(int resolution) async {
    state = state.copyWith(defaultVideoResolution: resolution);
    await _prefs.setInt(_kDefaultVideoRes, resolution);
    await _syncServicePrefs(state);
  }

  Future<void> setDefaultVideoFormat(String format) async {
    state = state.copyWith(defaultVideoFormat: format);
    await _prefs.setString(_kDefaultVideoFmt, format);
    await _syncServicePrefs(state);
  }

  Future<void> setDefaultAudioFormat(String format) async {
    state = state.copyWith(defaultAudioFormat: format);
    await _prefs.setString(_kDefaultAudioFmt, format);
    await _syncServicePrefs(state);
  }

  Future<void> setDefaultAudioBitrateKbps(int kbps) async {
    state = state.copyWith(defaultAudioBitrateKbps: kbps);
    await _prefs.setInt(_kDefaultAudioBitrate, kbps);
    await _syncServicePrefs(state);
  }

  Future<void> setDownloadLocation(DownloadLocationOption option) async {
    state = state.copyWith(downloadLocation: option);
    await _prefs.setString(_kLocation, option.key);
    await _syncServicePrefs(state);
  }

  Future<void> setWifiOnly(bool value) async {
    state = state.copyWith(wifiOnly: value);
    await _prefs.setBool(_kWifiOnly, value);
    await _syncServicePrefs(state);
  }

  Future<void> setBackgroundDownloads(bool value) async {
    state = state.copyWith(backgroundDownloads: value);
    await _prefs.setBool(_kBackground, value);
  }

  Future<void> setNotificationsEnabled(bool value) async {
    state = state.copyWith(notificationsEnabled: value);
    await _prefs.setBool(_kNotifications, value);
    await _syncServicePrefs(state);
  }

  Future<void> setAutoDetectClipboard(bool value) async {
    state = state.copyWith(autoDetectClipboard: value);
    await _prefs.setBool(_kClipboardDetect, value);
  }

  Future<void> setIgnoredUpdateVersionCode(int versionCode) async {
    state = state.copyWith(ignoredUpdateVersionCode: versionCode);
    await _prefs.setInt(_kIgnoredUpdateCode, versionCode);
  }

  Future<void> setReferredByCode(String rawCode) async {
    final norm = AppConstants.normalizeReferralCode(rawCode);
    state = state.copyWith(referredByCode: norm);
    await _prefs.setString(_kReferredByCode, norm);
  }

  Future<void> setMaxConcurrentDownloads(int count) async {
    final normalized = count <= 0 ? 0 : count.clamp(1, 32);
    state = state.copyWith(maxConcurrentDownloads: normalized);
    await _prefs.setInt(_kMaxConcurrent, normalized);
    await _syncServicePrefs(state);
  }

  Future<void> setFontOption(AppFontOption option) async {
    state = state.copyWith(fontOption: option);
    await _prefs.setString(_kFontOption, option.key);
  }

  Future<void> setThemeStyle(AppThemeStyle style) async {
    state = state.copyWith(themeStyle: style);
    await _prefs.setString(_kThemeStyle, style.key);
  }

  Future<void> setKioskRegion(String regionCode) async {
    final norm = regionCode.trim().toUpperCase();
    if (norm.length != 2) return;
    state = state.copyWith(kioskRegion: norm);
    await _prefs.setString(_kKioskRegion, norm);
  }

  Future<void> _syncServicePrefs(AppSettings s) async {
    try {
      await NativeBridge.instance.updateServicePrefs(
        defaultVideoRes: s.defaultVideoResolution,
        defaultVideoFormat: s.defaultVideoFormat,
        defaultAudioFormat: s.defaultAudioFormat,
        defaultAudioBitrate: s.defaultAudioBitrateKbps,
        locationMode: s.downloadLocation.key,
        wifiOnly: s.wifiOnly,
        notificationsEnabled: s.notificationsEnabled,
        maxConcurrentDownloads: s.maxConcurrentDownloads,
      );
    } catch (_) {
      // Ignore in widget tests
    }
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);
