import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'win_crypto.dart';
import 'win_storage.dart';

/// Windows-native persistent cookie store (DPAPI-protected) converting either
/// Netscape `cookies.txt` exports or raw `Cookie:` headers into an on-disk
/// Netscape cookie jar passed to `yt-dlp.exe --cookies`.
class WinCookieStore {
  WinCookieStore._();

  static const String _encFile = 'win_cookies.dat';
  static const String _runtimeFile = 'win_cookies_runtime.txt';

  static Future<File> _encPath() async {
    final appDir = await WinStorage.getAppDataDir();
    return File(p.join(appDir.path, _encFile));
  }

  static Future<File> _runtimePath() async {
    final appDir = await WinStorage.getAppDataDir();
    return File(p.join(appDir.path, _runtimeFile));
  }

  static Future<Map<String, dynamic>> setRawCookies(
    String rawText, {
    String defaultDomain = 'instagram.com',
  }) async {
    final parsed = parseToNetscape(rawText, defaultDomain: defaultDomain);
    final encFile = await _encPath();
    final rtFile = await _runtimePath();

    if (parsed.count == 0) {
      return clear();
    }

    final payload = jsonEncode({
      'defaultDomain': defaultDomain,
      'domains': parsed.domains,
      'count': parsed.count,
      'netscape': parsed.netscapeContent,
    });
    await encFile.writeAsString(WinCrypto.protectSecret(payload), flush: true);
    await rtFile.writeAsString(parsed.netscapeContent, flush: true);

    return {
      'configured': true,
      'count': parsed.count,
      'domains': parsed.domains,
    };
  }

  static Future<Map<String, dynamic>> clear() async {
    try {
      final enc = await _encPath();
      if (await enc.exists()) await enc.delete();
    } catch (_) {}
    try {
      final rt = await _runtimePath();
      if (await rt.exists()) await rt.delete();
    } catch (_) {}
    return const {'configured': false, 'count': 0, 'domains': <String>[]};
  }

  static Future<Map<String, dynamic>> getSummary() async {
    try {
      final enc = await _encPath();
      if (!await enc.exists()) {
        return const {'configured': false, 'count': 0, 'domains': <String>[]};
      }
      final decrypted = WinCrypto.unprotectSecret(await enc.readAsString());
      if (decrypted == null || decrypted.isEmpty) {
        return const {'configured': false, 'count': 0, 'domains': <String>[]};
      }
      final map = jsonDecode(decrypted) as Map<String, dynamic>;
      final count = (map['count'] as num?)?.toInt() ?? 0;
      final domains =
          (map['domains'] as List?)?.whereType<String>().toList() ?? const [];
      return {
        'configured': count > 0,
        'count': count,
        'domains': domains,
      };
    } catch (_) {
      return const {'configured': false, 'count': 0, 'domains': <String>[]};
    }
  }

  /// Ensures `win_cookies_runtime.txt` exists when cookies are saved and returns
  /// its file path for `yt-dlp --cookies`, or `null` if no cookies are configured.
  static Future<String?> getYtDlpCookiesFilePath() async {
    try {
      final rt = await _runtimePath();
      if (await rt.exists() && await rt.length() > 10) {
        return rt.path;
      }
      final enc = await _encPath();
      if (!await enc.exists()) return null;
      final decrypted = WinCrypto.unprotectSecret(await enc.readAsString());
      if (decrypted == null || decrypted.isEmpty) return null;
      final map = jsonDecode(decrypted) as Map<String, dynamic>;
      final netscape = '${map['netscape'] ?? ''}';
      if (netscape.trim().isEmpty) return null;
      await rt.writeAsString(netscape, flush: true);
      return rt.path;
    } catch (_) {
      return null;
    }
  }

  /// Pure converter accepting either Netscape cookies.txt OR `k=v; ...` strings.
  static ({int count, List<String> domains, String netscapeContent}) parseToNetscape(
    String rawText, {
    String defaultDomain = 'instagram.com',
  }) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      return (count: 0, domains: const [], netscapeContent: '');
    }

    final lines = trimmed.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final outLines = <String>['# Netscape HTTP Cookie File'];
    final domains = <String>{};
    int count = 0;

    for (final lineRaw in lines) {
      final line = lineRaw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parts = line.split('\t');
      if (parts.length >= 7) {
        final dom = _normalizeDomain(parts[0]);
        final name = parts[5].trim();
        if (dom.isNotEmpty && name.isNotEmpty) {
          domains.add(dom);
          outLines.add(line);
          count++;
        }
      }
    }

    if (count > 0) {
      return (
        count: count,
        domains: domains.toList()..sort(),
        netscapeContent: '${outLines.join('\n')}\n',
      );
    }

    // Parse HTTP Cookie header string: "sessionid=abc; csrftoken=xyz"
    final body = trimmed
        .replaceFirst(RegExp(r'^cookie\s*:\s*', caseSensitive: false), '')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ';');
    final cleanDomain = _normalizeDomain(defaultDomain);
    final dom = cleanDomain.isEmpty ? 'instagram.com' : cleanDomain;
    final netscapeDomain = '.$dom';
    final expiry = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 31536000;

    for (final pair in body.split(';')) {
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final name = pair.substring(0, eq).trim();
      final value = pair.substring(eq + 1).trim();
      if (name.isEmpty || name.contains(' ')) continue;
      outLines.add('$netscapeDomain\tTRUE\t/\tTRUE\t$expiry\t$name\t$value');
      domains.add(dom);
      count++;
    }

    if (count == 0) {
      return (count: 0, domains: const [], netscapeContent: '');
    }

    return (
      count: count,
      domains: domains.toList()..sort(),
      netscapeContent: '${outLines.join('\n')}\n',
    );
  }

  static String _normalizeDomain(String raw) {
    var s = raw.trim().toLowerCase();
    if (s.startsWith('http://') || s.startsWith('https://')) {
      s = Uri.tryParse(s)?.host.toLowerCase() ?? '';
    }
    while (s.startsWith('.')) {
      s = s.substring(1);
    }
    while (s.endsWith('.')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }
}
