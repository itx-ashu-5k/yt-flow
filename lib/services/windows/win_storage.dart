import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Resolves Windows Desktop storage directories (`Downloads/YT Flow/{Video,Music,Images}`),
/// app-data Private Vault folders, temp cache, and binary tool locations (`yt-dlp.exe`, `ffmpeg.exe`).
class WinStorage {
  WinStorage._();

  static Directory? _appDataOverride;

  static void setAppDataDirForTesting(Directory? dir) {
    _appDataOverride = dir;
  }

  static Future<Directory> getAppDataDir() async {
    final dir = _appDataOverride ?? await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<Directory> getPartsDir() async {
    final appDir = await getAppDataDir();
    final parts = Directory(p.join(appDir.path, 'ytflow_parts'));
    if (!await parts.exists()) {
      await parts.create(recursive: true);
    }
    return parts;
  }

  static Directory getPublicBaseDir() {
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    return Directory(p.join(home, 'Downloads', 'YT Flow'));
  }

  static Directory getPublicCategoryDir(String mediaKind) {
    final sub = switch (mediaKind.toLowerCase()) {
      'video' => 'Video',
      'image' => 'Images',
      _ => 'Music',
    };
    final dir = Directory(p.join(getPublicBaseDir().path, sub));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  static Future<Directory> getVaultRootDir() async {
    final appDir = await getAppDataDir();
    final vault = Directory(p.join(appDir.path, 'private_vault'));
    if (!await vault.exists()) {
      await vault.create(recursive: true);
    }
    return vault;
  }

  static Future<Directory> getVaultMediaDir(String mediaKind) async {
    final sub = switch (mediaKind.toLowerCase()) {
      'video' => 'videos',
      'image' => 'images',
      _ => 'audio',
    };
    final root = await getVaultRootDir();
    final dir = Directory(p.join(root.path, sub));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static String sanitizeFileName(String raw, {String fallback = 'YT Flow Media'}) {
    var cleaned = raw
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) cleaned = fallback;
    if (cleaned.length > 96) {
      cleaned = cleaned.substring(0, 96).trim();
    }
    return cleaned;
  }

  static Future<File> saveCompletedFile({
    required File sourceFile,
    required String title,
    required String extension,
    required String mediaKind,
    required String locationMode,
  }) async {
    final safeBase = sanitizeFileName(title);
    final ext = extension.toLowerCase().replaceAll('.', '');
    final isPrivate = locationMode == 'private_vault';
    final destDir = isPrivate
        ? await getVaultMediaDir(mediaKind)
        : getPublicCategoryDir(mediaKind);

    var target = File(p.join(destDir.path, '$safeBase.$ext'));
    int counter = 1;
    while (await target.exists()) {
      target = File(p.join(destDir.path, '$safeBase ($counter).$ext'));
      counter++;
    }

    try {
      return await sourceFile.rename(target.path);
    } catch (_) {
      final copied = await sourceFile.copy(target.path);
      try {
        await sourceFile.delete();
      } catch (_) {}
      return copied;
    }
  }

  static String? findBundledExecutable(String exeName) {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = [
      p.join(exeDir, 'bin', exeName),
      p.join(exeDir, exeName),
      p.join(Directory.current.path, 'bin', exeName),
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return exeName; // Fallback to system PATH
  }

  static Future<int> getTempCacheBytes() async {
    final parts = await getPartsDir();
    int total = 0;
    await for (final entity in parts.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }

  static Future<int> clearTempCache() async {
    final parts = await getPartsDir();
    int cleared = 0;
    await for (final entity in parts.list(recursive: false, followLinks: false)) {
      if (entity is File) {
        cleared += await entity.length();
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
    return cleared;
  }

  static Future<int> getFreeDiskBytes() async {
    if (!Platform.isWindows) return 0;
    try {
      final base = getPublicBaseDir().path;
      final drive = base.length >= 2 && base[1] == ':' ? base.substring(0, 2) : 'C:';
      final res = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        "(Get-PSDrive -Name '${drive[0]}').Free",
      ]);
      if (res.exitCode == 0) {
        return int.tryParse('${res.stdout}'.trim()) ?? 0;
      }
    } catch (_) {}
    return 0;
  }

  static Future<bool> openUrl(String url) async {
    try {
      await Process.start('cmd', ['/c', 'start', '', url], runInShell: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openFile(String path) async {
    if (path.isEmpty || !File(path).existsSync()) return false;
    try {
      await Process.start('cmd', ['/c', 'start', '', path], runInShell: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> revealInExplorer(String path) async {
    if (path.isEmpty) return false;
    try {
      if (File(path).existsSync()) {
        await Process.start('explorer.exe', ['/select,$path']);
        return true;
      }
      if (Directory(path).existsSync()) {
        await Process.start('explorer.exe', [path]);
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Opens the native Windows OpenFileDialog via PowerShell STA without needing
  /// Android-conflicting Flutter plugins.
  static Future<List<String>> pickMediaFiles() async {
    if (!Platform.isWindows) return const [];
    try {
      const script = r'''
Add-Type -AssemblyName System.Windows.Forms
$dlg = New-Object System.Windows.Forms.OpenFileDialog
$dlg.Multiselect = $true
$dlg.Title = "Select Videos, Music or Photos to Hide"
$dlg.Filter = "Media Files|*.mp4;*.webm;*.mkv;*.mov;*.mp3;*.m4a;*.opus;*.wav;*.jpg;*.jpeg;*.png;*.webp|All Files|*.*"
if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
  $dlg.FileNames | ConvertTo-Json -Compress
}
''';
      final res = await Process.run(
        'powershell',
        ['-NoProfile', '-STA', '-Command', script],
      );
      if (res.exitCode != 0) return const [];
      final raw = '${res.stdout}'.trim();
      if (raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is String) return [decoded];
      if (decoded is List) return decoded.whereType<String>().toList();
    } catch (_) {}
    return const [];
  }
}
