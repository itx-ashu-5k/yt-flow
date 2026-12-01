/// Central application constants for YT Flow.
class AppConstants {
  AppConstants._();

  static const String appName = 'YT Flow';
  static const String appVersion = '1.5.1';
  static const int appBuildNumber = 5009;
  static const String developerName = 'Ashish';
  static const String developerWebsite = 'https://itx-ashu-5k.github.io/CV/';
  static const String updateManifestUrl =
      'https://raw.githubusercontent.com/itx-ashu-5k/yt-flow/main/version.json';
  static const String appTagline = 'Lightweight Video & Audio Downloader';

  // Direct UPI, Pro Plans & Developer Support Contacts
  static const String upiId = 'ashishkhardah-1@oksbi';
  static const String upiPayeeName = 'Ashish Sharma';
  static const String supportTelegramHandle = '@Developer_ashish_007';
  static const String supportTelegramUrl = 'https://t.me/Developer_ashish_007';
  static const String supportEmail = 'ashishkhardah@gmail.com';

  static const int proMonthlyPriceInr = 29;
  static const int proYearlyPriceInr = 199;
  static const int proLifetimePriceInr = 299;
  static const List<int> donationAmountsInr = [29, 51, 99];

  static String buildUpiUri({String amount = '', String note = 'YT Flow'}) {
    final params = <String, String>{
      'pa': upiId,
      'pn': upiPayeeName,
      'cu': 'INR',
      'tn': note,
      if (amount.trim().isNotEmpty) 'am': amount.trim(),
    };
    return Uri(
      scheme: 'upi',
      host: 'pay',
      queryParameters: params,
    ).toString();
  }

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
