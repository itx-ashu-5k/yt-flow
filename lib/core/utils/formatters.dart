import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

/// Human-friendly byte, duration, speed, and URL helpers.
class Formatters {
  Formatters._();

  static String bytes(int? value, {bool estimated = false}) {
    if (value == null || value <= 0) return 'Unknown size';
    final prefix = estimated ? '~' : '';
    if (value < 1024) return '$prefix$value B';
    if (value < 1024 * 1024) {
      return '$prefix${(value / 1024).toStringAsFixed(1)} KB';
    }
    if (value < 1024 * 1024 * 1024) {
      return '$prefix${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '$prefix${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static String speed(int bytesPerSec) {
    if (bytesPerSec <= 0) return '';
    if (bytesPerSec < 1024) return '$bytesPerSec B/s';
    if (bytesPerSec < 1024 * 1024) {
      return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
    }
    return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }

  static String duration(int totalSeconds) {
    if (totalSeconds <= 0) return '0:00';
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  static String date(int epochMs) {
    if (epochMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    return DateFormat('dd MMM, hh:mm a').format(dt);
  }

  static String views(int count) {
    if (count <= 0) return '';
    if (count >= 1000000000) {
      return '${(count / 1000000000).toStringAsFixed(1)}B views';
    }
    if (count >= 1000000) {
      return '${(count / 1000000).toStringAsFixed(1)}M views';
    }
    if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(1)}K views';
    }
    return '$count views';
  }

  static bool looksLikeYouTubeUrl(String text) {
    final trimmed = text.trim().toLowerCase();
    return trimmed.contains('youtube.com/') ||
        trimmed.contains('youtu.be/') ||
        trimmed.contains('music.youtube.com/');
  }

  static bool looksLikeSocialUrl(String text) {
    final trimmed = text.trim().toLowerCase();
    return trimmed.contains('instagram.com/') ||
        trimmed.contains('instagr.am/') ||
        trimmed.contains('ddinstagram.com/') ||
        trimmed.contains('facebook.com/') ||
        trimmed.contains('fb.watch/') ||
        trimmed.contains('fb.com/');
  }

  static bool looksLikeSupportedUrl(String text) =>
      looksLikeYouTubeUrl(text) || looksLikeSocialUrl(text);

  static String extractSupportedUrl(String text) {
    final trimmed = text.trim();
    final match = RegExp(r'https?://[^\s<>"]+').firstMatch(trimmed);
    if (match != null) {
      final candidate = match.group(0)!.replaceAll(RegExp(r'[.,)\]]+$'), '');
      if (looksLikeSupportedUrl(candidate)) return candidate;
    }
    return trimmed;
  }

  static String platformLabel(String platform, String subType) {
    final p = platform.toLowerCase();
    final t = subType.toLowerCase();
    if (p == 'instagram') {
      return switch (t) {
        'reel' => 'Instagram Reel',
        'photo' => 'Instagram Photo',
        'carousel' => 'Instagram Carousel',
        _ => 'Instagram Video',
      };
    }
    if (p == 'facebook') {
      return switch (t) {
        'reel' => 'Facebook Reel',
        'photo' => 'Facebook Photo',
        'carousel' => 'Facebook Photos',
        _ => 'Facebook Video',
      };
    }
    return switch (t) {
      'photo' => 'YouTube Photo',
      'carousel' => 'YouTube Post',
      _ => 'YouTube',
    };
  }

  static String resolutionLabel(int height) {
    if (height >= 2160) return '4K';
    return '${height}p';
  }

  /// Extracts a clean user-facing error message from [PlatformException] or
  /// arbitrary thrown errors, never leaking raw `"null)"` suffixes.
  static String extractErrorMessage(Object error, String fallback) {
    String raw = '';
    if (error is PlatformException) {
      raw = (error.message ?? '').trim();
      if (raw.isEmpty && error.details is String) {
        raw = (error.details as String).trim();
      }
    } else {
      raw = error.toString().trim();
      if (raw.startsWith('PlatformException(')) {
        final inner = raw.substring(18, raw.endsWith(')') ? raw.length - 1 : raw.length);
        final parts = inner.split(',');
        if (parts.length >= 2) {
          raw = parts[1].trim();
        }
      }
      raw = raw
          .replaceFirst(RegExp(r'^(Exception|StateError|FormatException):\s*'), '')
          .trim();
    }
    if (raw.isEmpty || raw.toLowerCase() == 'null' || raw.toLowerCase() == 'null)') {
      return fallback;
    }
    return raw;
  }
}
