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

  static bool looksLikeAnyUrl(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('https://') ||
        lower.startsWith('http://') ||
        lower.startsWith('www.')) {
      return true;
    }
    if (RegExp(r'https?://[^\s<>"]+', caseSensitive: false).hasMatch(trimmed)) {
      return true;
    }
    if (!trimmed.contains(' ') &&
        RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+(?::\d+)?(/.*)?$',
                caseSensitive: false)
            .hasMatch(lower) &&
        !lower.endsWith('.mp4') &&
        !lower.endsWith('.mp3') &&
        lower.contains('/')) {
      return true;
    }
    return looksLikeYouTubeUrl(text) || looksLikeSocialUrl(text);
  }

  static bool looksLikeSupportedUrl(String text) => looksLikeAnyUrl(text);

  static String extractAnyUrl(String text) {
    final trimmed = text.trim();
    final match = RegExp(r'https?://[^\s<>"]+').firstMatch(trimmed);
    if (match != null) {
      return match.group(0)!.replaceAll(RegExp(r'[.,)\]]+$'), '');
    }
    return trimmed;
  }

  static String extractSupportedUrl(String text) => extractAnyUrl(text);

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
    if (p == 'x') {
      return switch (t) {
        'photo' || 'carousel' => 'X / Twitter Photo',
        _ => 'X / Twitter Video',
      };
    }
    if (p == 'reddit') {
      return t == 'photo' ? 'Reddit Photo' : 'Reddit Video';
    }
    if (p == 'pinterest') {
      return t == 'video' ? 'Pinterest Video' : 'Pinterest Pin';
    }
    if (p == 'vimeo') return 'Vimeo Video';
    if (p == 'dailymotion') return 'Dailymotion';
    if (p == 'soundcloud') return 'SoundCloud';
    if (p == 'bandcamp') return 'Bandcamp';
    if (p == 'web') {
      return switch (t) {
        'file' => 'Direct File',
        'audio' => 'Web Audio',
        'photo' || 'carousel' => 'Web Image',
        _ => 'Web Media',
      };
    }
    return 'YouTube';
  }

  static String resolutionLabel(int height) {
    if (height >= 2160) return '4K';
    return '${height}p';
  }
}
