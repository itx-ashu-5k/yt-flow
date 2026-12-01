import 'package:material_ui/material_ui.dart';

/// Parsed app update metadata returned by native release manifest check.
@immutable
class AppUpdateInfo {
  final bool hasUpdate;
  final String currentVersion;
  final int currentVersionCode;
  final String latestVersion;
  final int versionCode;
  final String changelog;
  final String apkUrl;
  final bool canInstallPackages;

  const AppUpdateInfo({
    required this.hasUpdate,
    required this.currentVersion,
    required this.currentVersionCode,
    required this.latestVersion,
    required this.versionCode,
    required this.changelog,
    required this.apkUrl,
    required this.canInstallPackages,
  });

  factory AppUpdateInfo.fromMap(Map<dynamic, dynamic> map) {
    return AppUpdateInfo(
      hasUpdate: map['hasUpdate'] == true,
      currentVersion: (map['currentVersion'] as String?) ?? '',
      currentVersionCode: (map['currentVersionCode'] as num?)?.toInt() ?? 0,
      latestVersion: (map['latestVersion'] as String?) ?? '',
      versionCode: (map['versionCode'] as num?)?.toInt() ?? 0,
      changelog: (map['changelog'] as String?) ?? '',
      apkUrl: (map['apkUrl'] as String?) ?? '',
      canInstallPackages: map['canInstallPackages'] != false,
    );
  }

  /// Returns true when the startup update dialog should prompt the user.
  bool shouldPrompt({required int ignoredVersionCode, bool manual = false}) {
    if (!hasUpdate || apkUrl.isEmpty) return false;
    if (manual) return true;
    return versionCode > ignoredVersionCode;
  }
}
