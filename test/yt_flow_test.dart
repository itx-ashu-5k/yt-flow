import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Scaffold, TextField;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:yt_flow/core/constants/app_constants.dart';
import 'package:yt_flow/core/utils/formatters.dart';
import 'package:yt_flow/main.dart';
import 'package:yt_flow/models/app_settings.dart';
import 'package:yt_flow/models/app_update_info.dart';
import 'package:yt_flow/models/download_item.dart';
import 'package:yt_flow/models/media_analysis.dart';
import 'package:yt_flow/models/pro_status.dart';
import 'package:yt_flow/providers/downloads_provider.dart';
import 'package:yt_flow/providers/pro_provider.dart';
import 'package:yt_flow/providers/settings_provider.dart';
import 'package:yt_flow/screens/settings/pro_upgrade_screen.dart';
import 'package:yt_flow/screens/settings/referral_screen.dart';
import 'package:yt_flow/screens/settings/settings_screen.dart';
import 'package:yt_flow/screens/shell/main_shell.dart';
import 'package:yt_flow/utils/pro_clipboard_helper.dart';
import 'package:yt_flow/widgets/pro_clipboard_dialog.dart';
import 'package:yt_flow/widgets/upi_qr_card.dart';

class _FakeDownloadsNotifier extends DownloadsNotifier {
  @override
  List<DownloadItem> build() => const [];
}

void main() {
  group('Formatters', () {
    test('formats byte units cleanly', () {
      expect(Formatters.bytes(0), 'Unknown size');
      expect(Formatters.bytes(512), '512 B');
      expect(Formatters.bytes(1536), '1.5 KB');
      expect(Formatters.bytes(5 * 1024 * 1024, estimated: true), '~5.0 MB');
    });

    test('formats durations and resolutions', () {
      expect(Formatters.duration(65), '1:05');
      expect(Formatters.duration(3661), '1:01:01');
      expect(Formatters.resolutionLabel(1080), '1080p');
      expect(Formatters.resolutionLabel(2160), '4K');
    });

    test('detects YouTube links', () {
      expect(
        Formatters.looksLikeYouTubeUrl('https://youtu.be/dQw4w9WgXcQ'),
        isTrue,
      );
      expect(
        Formatters.looksLikeYouTubeUrl('https://www.youtube.com/watch?v=abc'),
        isTrue,
      );
      expect(Formatters.looksLikeYouTubeUrl('lofi chill beats'), isFalse);
    });
  });

  group('Models', () {
    test('DownloadItem DB serialization roundtrip', () {
      const item = DownloadItem(
        id: 'task-1',
        title: 'Sample Track',
        uploader: 'Ashish',
        pageUrl: 'https://youtu.be/test',
        thumbnailUrl: 'https://i.ytimg.com/vi/test/hqdefault.jpg',
        mediaKind: 'audio',
        format: 'MP3',
        qualityLabel: '192 kbps',
        resolution: 0,
        bitrateKbps: 192,
        videoUrl: '',
        audioUrl: 'https://example.com/audio',
        needsMuxing: false,
        needsTranscode: true,
        videoItag: -1,
        audioItag: 140,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 4096,
        totalBytes: 4096,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/audio/1',
        displayPath: 'Music/YT Flow/Sample.mp3',
        mimeType: 'audio/mpeg',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000005000,
      );

      final map = item.toDbMap();
      final decoded = DownloadItem.fromDbMap(map);
      expect(decoded.id, item.id);
      expect(decoded.format, 'MP3');
      expect(decoded.status, DownloadStatus.completed);
      expect(decoded.duplicateSignature, item.duplicateSignature);
    });

    test('AnalyzedVideo parses video and audio stream maps', () {
      final parsed = AnalyzedVideo.fromMap({
        'id': 'v1',
        'title': 'Demo Video',
        'url': 'https://youtube.com/watch?v=v1',
        'uploader': 'Creator',
        'durationSeconds': 125,
        'thumbnailUrl': 'https://i.ytimg.com/vi/v1/hqdefault.jpg',
        'viewCount': 5400,
        'videoOptions': [
          {
            'resolution': 1080,
            'qualityLabel': '1080p',
            'format': 'MP4',
            'codec': 'avc1',
            'fps': 60,
            'bitrateBps': 2500000,
            'estimatedBytes': 25000000,
            'isEstimatedSize': false,
            'needsMuxing': true,
            'videoUrl': 'https://example.com/v',
            'audioUrl': 'https://example.com/a',
            'videoItag': 299,
            'audioItag': 140,
            'videoSizeBytes': 22000000,
          },
        ],
        'audioOptions': [
          {
            'format': 'MP3',
            'bitrateKbps': 320,
            'qualityLabel': '320 kbps',
            'codec': 'mp3',
            'estimatedBytes': 5000000,
            'isEstimatedSize': true,
            'needsTranscode': true,
            'audioUrl': 'https://example.com/a',
            'audioItag': 140,
            'sourceMime': 'audio/mp4',
          },
        ],
        'audioTracks': [
          {
            'trackKey': 'en|true|false|false',
            'trackId': 'en.4',
            'label': 'English (Original)',
            'languageCode': 'en',
            'isOriginal': true,
            'isAutoDubbed': false,
            'm4aAudioUrl': 'https://example.com/en.m4a',
            'm4aAudioItag': 140,
            'm4aBytes': 3000000,
            'opusAudioUrl': 'https://example.com/en.webm',
            'opusAudioItag': 251,
            'opusBytes': 2800000,
            'bestAudioUrl': 'https://example.com/en.m4a',
            'bestAudioItag': 140,
            'bestBytes': 3000000,
          },
          {
            'trackKey': 'hi|false|false|false',
            'trackId': 'hi.4',
            'label': 'Hindi',
            'languageCode': 'hi',
            'isOriginal': false,
            'isAutoDubbed': false,
            'm4aAudioUrl': 'https://example.com/hi.m4a',
            'm4aAudioItag': 140,
            'm4aBytes': 3100000,
            'opusAudioUrl': 'https://example.com/hi.webm',
            'opusAudioItag': 251,
            'opusBytes': 2900000,
            'bestAudioUrl': 'https://example.com/hi.m4a',
            'bestAudioItag': 140,
            'bestBytes': 3100000,
          },
        ],
      });

      expect(parsed.videoOptions.single.resolution, 1080);
      expect(parsed.videoOptions.single.format, 'MP4');
      expect(parsed.audioOptions.single.bitrateKbps, 320);
      expect(parsed.audioTracks.length, 2);
      expect(parsed.defaultAudioTrack?.languageCode, 'en');
      expect(parsed.audioTracks[1].audioUrlForContainer('MP4'), 'https://example.com/hi.m4a');
      expect(parsed.audioTracks[1].audioUrlForContainer('WebM'), 'https://example.com/hi.webm');
      expect(
        DownloadLocationOption.fromKey('downloads'),
        DownloadLocationOption.downloads,
      );
    });

    test('AppUpdateInfo parses manifest & respects ignored version code', () {
      final info = AppUpdateInfo.fromMap({
        'hasUpdate': true,
        'currentVersion': '1.3.0',
        'currentVersionCode': 6,
        'latestVersion': '1.4.0',
        'versionCode': 7,
        'changelog': 'New improvements',
        'apkUrl':
            'https://github.com/itx-ashu-5k/yt-flow/releases/download/v1.4.0/app.apk',
        'canInstallPackages': true,
      });

      expect(info.shouldPrompt(ignoredVersionCode: 0), isTrue);
      expect(info.shouldPrompt(ignoredVersionCode: 6), isTrue);
      expect(info.shouldPrompt(ignoredVersionCode: 7), isFalse);
      expect(info.shouldPrompt(ignoredVersionCode: 7, manual: true), isTrue);
    });

    test('ProStatus & UPI URI generation work cleanly', () {
      final pro = ProStatus.fromMap({
        'isPro': true,
        'planCode': 'l',
        'planLabel': 'Lifetime Pro',
        'expiresAtMs': 0,
        'keyId': 'ab12cd34',
      });
      expect(pro.isPro, isTrue);
      expect(pro.isLifetime, isTrue);

      final uri = AppConstants.buildUpiUri(amount: '199', note: 'YT Flow Yearly Pro');
      expect(uri, contains('pa=ashishkhardah-1%40oksbi'));
      expect(uri, contains('pn=Ashish+Sharma'));
      expect(uri, contains('am=199'));
      expect(uri, contains('cu=INR'));
    });
  });

  group('UI Navigation & Branding', () {
    testWidgets('renders 4 tabs (Home, Downloads, History, Settings) and developer website', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
          ],
          child: const YtFlowApp(homeOverride: MainShell()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('YT Flow'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Downloads'), findsOneWidget);
      expect(find.text('History'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Video'), findsNothing);
      expect(find.text('Audio'), findsNothing);
      expect(find.text('Quick Download Settings'), findsNothing);

      await tester.tap(find.text('Downloads'));
      await tester.pumpAndSettle();
      expect(find.text('Download Queue Ready'), findsOneWidget);

      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Media Files Saved'), findsOneWidget);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('App Theme'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('About YT Flow'),
        200,
        scrollable: find.descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(find.text('About YT Flow'));
      await tester.pumpAndSettle();
      expect(find.text('Developer Website'), findsNothing);
      expect(find.text('https://itx-ashu-5k.github.io/CV/'), findsNothing);
      expect(find.text('About YT Flow'), findsOneWidget);
      expect(find.textContaining('Ashish'), findsOneWidget);

      await tester.tap(find.text('About YT Flow'));
      await tester.pumpAndSettle();
      expect(find.text('Visit Developer Website'), findsOneWidget);
      expect(find.text('https://itx-ashu-5k.github.io/CV/'), findsOneWidget);
    });

    testWidgets('UpiQrCard renders offline QR code cleanly', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
          ],
          child: YtFlowApp(
            homeOverride: Scaffold(
              body: UpiQrCard(
                upiUri: AppConstants.buildUpiUri(amount: '29', note: 'Support YT Flow'),
                caption: AppConstants.upiId,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ashishkhardah-1@oksbi'), findsOneWidget);
      expect(find.byType(UpiQrCard), findsOneWidget);
    });

    test('ProClipboardHelper extracts token from wrapped message and filters safely', () {
      String makeToken(String plan, int expSec, String id) {
        final payload = base64Url
            .encode(utf8.encode(jsonEncode({'p': plan, 'e': expSec, 'i': 1700000000, 'id': id})))
            .replaceAll('=', '');
        return 'YTF1.$payload.ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789';
      }

      final lifetimeToken = makeToken('l', 0, 'ashish_life');
      final wrappedMsg = 'Thanks for supporting YT Flow!\n$lifetimeToken\nEnjoy 4K downloads!';
      expect(ProClipboardHelper.extractProKey(wrappedMsg), lifetimeToken);

      final preview = ProClipboardHelper.peekMetadata(lifetimeToken);
      expect(preview, isNotNull);
      expect(preview!.planLabel, 'Lifetime Plan');
      expect(preview.keyId, 'ashish_life');

      // Free user gets prompted cleanly
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          wrappedMsg,
          const ProStatus(),
          null,
        ),
        lifetimeToken,
      );

      // Dismissed token is skipped
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          wrappedMsg,
          const ProStatus(),
          lifetimeToken,
        ),
        isNull,
      );

      // Already-active Lifetime user is never interrupted when copying keys for customers
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          makeToken('m', 4000000000, 'buyer_01'),
          const ProStatus(isPro: true, planCode: 'l', planLabel: 'Lifetime Pro', keyId: 'ashish_life'),
          null,
        ),
        isNull,
      );

      // Expired key is skipped automatically
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          makeToken('m', 1577836800, 'old_01'),
          const ProStatus(),
          null,
          nowMs: 1800000000000,
        ),
        isNull,
      );
    });

    testWidgets('ProKeyClipboardDialog activates copied key in 1 tap', (tester) async {
      final payload = base64Url
          .encode(utf8.encode(jsonEncode({'p': 'l', 'e': 0, 'i': 1700000000, 'id': 'k_one_tap'})))
          .replaceAll('=', '');
      final fakeToken = 'YTF1.$payload.ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789';

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': 'Here is your Pro key:\n$fakeToken'};
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakePro = _FakeProNotifier();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
            proProvider.overrideWith(() => fakePro),
          ],
          child: const YtFlowApp(homeOverride: MainShell()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(find.byType(ProKeyClipboardDialog), findsOneWidget);
      expect(find.text('Pro Key Detected'), findsOneWidget);
      expect(find.text('Lifetime Plan'), findsOneWidget);
      expect(find.text('1-Tap Activate'), findsOneWidget);

      await tester.tap(find.text('1-Tap Activate'));
      await tester.pumpAndSettle();

      expect(fakePro.lastActivatedKey, fakeToken);
      expect(find.byType(ProKeyClipboardDialog), findsNothing);
    });

    test('Referral helpers normalize codes and build Telegram & Landing links', () {
      expect(AppConstants.normalizeReferralCode('rahul24'), 'YTF-RAHUL24');
      expect(AppConstants.normalizeReferralCode('ytf-ashu'), 'YTF-ASHU');
      expect(AppConstants.normalizeReferralCode('x'), '');

      final link = AppConstants.buildReferralLink('rahul24');
      expect(link, 'https://itx-ashu-5k.github.io/yt-flow/?ref=YTF-RAHUL24');

      final tgUrl = AppConstants.buildProPaymentTelegramUrl(
        planTitle: 'Yearly',
        priceInr: 199,
        referralCode: 'rahul24',
      );
      expect(tgUrl, contains('https://t.me/Developer_ashish_007?text='));
      expect(Uri.decodeQueryComponent(tgUrl), contains('Referred by: YTF-RAHUL24'));
    });

    testWidgets('ReferralScreen displays code and lets user customize it', (tester) async {
      SharedPreferences.setMockInitialValues({
        'ytf_referral_code': 'YTF-TEST24',
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
            proProvider.overrideWith(_FakeProNotifier.new),
          ],
          child: const YtFlowApp(homeOverride: ReferralScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('YTF-TEST24'), findsOneWidget);
      expect(
        find.text('https://itx-ashu-5k.github.io/yt-flow/?ref=YTF-TEST24'),
        findsOneWidget,
      );
      expect(find.text('Share Invite to College / Friends'), findsOneWidget);

      await tester.tap(find.text('Customize'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'ASHISH99');
      await tester.tap(find.text('Save Code'));
      await tester.pumpAndSettle();

      expect(find.text('YTF-ASHISH99'), findsOneWidget);
      expect(prefs.getString('ytf_referral_code'), 'YTF-ASHISH99');
    });

    testWidgets('ProUpgradeScreen attaches friend referral code to payment UI', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
            proProvider.overrideWith(_FakeProNotifier.new),
          ],
          child: const YtFlowApp(homeOverride: ProUpgradeScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Get Lifetime Pro FREE (5 Referrals)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Get Lifetime Pro FREE (5 Referrals)'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text("Friend's Referral Code (Optional)"),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text("Friend's Referral Code (Optional)"), findsOneWidget);
    });
  });
}

class _FakeProNotifier extends ProNotifier {
  String? lastActivatedKey;

  @override
  ProStatus build() => const ProStatus();

  @override
  Future<void> refresh() async {}

  @override
  Future<ProStatus> activateKey(String rawKey) async {
    lastActivatedKey = rawKey;
    const activated = ProStatus(
      isPro: true,
      planCode: 'l',
      planLabel: 'Lifetime Pro',
      keyId: 'k_one_tap',
    );
    state = activated;
    return activated;
  }
}
