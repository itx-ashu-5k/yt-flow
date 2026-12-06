/// Central application constants for YT Flow.
class AppConstants {
  AppConstants._();

  static const String appName = 'YT Flow';
  static const String appVersion = '1.9.7';
  static const int appBuildNumber = 5020;
  static const String developerName = 'Ashish';
  static const String landingPageUrl = 'https://itx-ashu-5k.github.io/yt-flow/';
  static const String developerWebsite = 'https://itx-ashu-5k.github.io/CV/';
  static const String updateManifestUrl =
      'https://raw.githubusercontent.com/itx-ashu-5k/yt-flow/main/version.json';
  static const String appTagline = 'Universal Video, Audio, Photo & Web Downloader';

  // Direct UPI, Pro Plans, Referral Deal & Developer Support Contacts
  static const String upiId = 'ashishkhardah-1@oksbi';
  static const String upiPayeeName = 'Ashish Sharma';
  static const String supportTelegramHandle = '@Developer_ashish_007';
  static const String supportTelegramUrl = 'https://t.me/Developer_ashish_007';
  static const String supportEmail = 'ashishkhardah@gmail.com';
  static const int referralTargetCount = 5;

  static const int proMonthlyPriceInr = 29;
  static const int proYearlyPriceInr = 199;
  static const int proLifetimePriceInr = 299;
  static const List<int> donationAmountsInr = [29, 51, 99];

  static String normalizeReferralCode(String raw) {
    final cleaned = raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9-]'), '');
    if (cleaned.isEmpty) return '';
    final normalized = cleaned.startsWith('YTF-')
        ? cleaned
        : 'YTF-${cleaned.replaceAll(RegExp(r'^-+'), '')}';
    if (normalized == 'YTF-' || normalized.length < 6) return '';
    return normalized.length > 20 ? normalized.substring(0, 20) : normalized;
  }

  static String buildReferralLink(String referralCode) {
    final norm = normalizeReferralCode(referralCode);
    if (norm.isEmpty) return landingPageUrl;
    return '$landingPageUrl?ref=${Uri.encodeQueryComponent(norm)}';
  }

  /// Opens the official landing page and syncs this device's locked referral code into browser storage.
  static String buildWebsiteSyncUrl(String referralCode) {
    final norm = normalizeReferralCode(referralCode);
    if (norm.isEmpty) return landingPageUrl;
    return '$landingPageUrl#sync=${Uri.encodeComponent(norm)}';
  }

  static String buildReferralShareMessage(String referralCode) {
    final norm = normalizeReferralCode(referralCode);
    final link = buildReferralLink(norm);
    final codePart = norm.isNotEmpty ? '\nMy Referral Code: $norm\n' : '\n';
    return 'Try YT Flow — 100% Ad-Free YouTube, Instagram Reels & Facebook Downloader APK for Android (Under 20 MB)! '
        '(4K Videos, Instagram Reels/Posts, FB Videos, Hindi Dubbed Audio & 320kbps MP3).'
        '$codePart'
        'Download Official APK: $link';
  }

  static String buildProPaymentTelegramUrl({
    required String planTitle,
    required int priceInr,
    String deviceCode = '',
    String referralCode = '',
  }) {
    final devNorm = normalizeReferralCode(deviceCode);
    final refNorm = normalizeReferralCode(referralCode);
    final devSuffix = devNorm.isNotEmpty ? ' | Device ID: $devNorm' : '';
    final refSuffix = refNorm.isNotEmpty ? ' | Referred by: $refNorm' : '';
    final msg =
        'Hi Ashish, I paid ₹$priceInr for YT Flow $planTitle Pro$devSuffix$refSuffix. Sending my payment screenshot for activation key.';
    return '$supportTelegramUrl?text=${Uri.encodeQueryComponent(msg)}';
  }

  static String buildClaimRewardTelegramUrl(String referralCode) {
    final norm = normalizeReferralCode(referralCode);
    final msg = norm.isNotEmpty
        ? 'Hi Ashish, I referred 5 friends to YT Flow Pro using my code $norm. Please verify & send my Free Lifetime Pro key!'
        : 'Hi Ashish, I completed 5 Pro referrals on YT Flow. Please verify & send my Free Lifetime Pro key!';
    return '$supportTelegramUrl?text=${Uri.encodeQueryComponent(msg)}';
  }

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
