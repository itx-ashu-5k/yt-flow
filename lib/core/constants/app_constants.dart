/// Central application constants for YT Flow.
class AppConstants {
  AppConstants._();

  static const String appName = 'YT Flow';
  static const String appVersion = '1.3.0';
  static const int appBuildNumber = 6;
  static const String developerName = 'Ashish';
  static const String developerWebsite = 'https://itx-ashu-5k.github.io/CV/';
  static const String updateManifestUrl =
      'https://raw.githubusercontent.com/itx-ashu-5k/yt-flow-releases/main/version.json';
  static const String appTagline = 'Lightweight Video & Audio Downloader';

  static const List<int> standardVideoResolutions = [
    144,
    240,
    360,
    480,
    720,
    1080,
    1440,
    2160,
  ];

  static const List<int> mp3BitratesKbps = [64, 128, 192, 256, 320];
}
