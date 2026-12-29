import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show
        BackButton,
        Drawer,
        ElevatedButton,
        Icons,
        NavigationBar,
        Scaffold,
        TabBar,
        TextField;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:yt_flow/core/constants/app_constants.dart';
import 'package:yt_flow/core/theme/app_theme.dart';
import 'package:yt_flow/core/utils/formatters.dart';
import 'package:yt_flow/main.dart';
import 'package:yt_flow/models/app_settings.dart';
import 'package:yt_flow/models/app_update_info.dart';
import 'package:yt_flow/models/download_item.dart';
import 'package:yt_flow/models/media_analysis.dart';
import 'package:yt_flow/models/pro_status.dart';
import 'package:yt_flow/providers/analyzer_provider.dart';
import 'package:yt_flow/providers/downloads_provider.dart';
import 'package:yt_flow/providers/media_player_provider.dart';
import 'package:yt_flow/providers/private_vault_provider.dart';
import 'package:yt_flow/providers/pro_provider.dart';
import 'package:yt_flow/providers/settings_provider.dart';
import 'package:yt_flow/screens/downloads/downloads_screen.dart';
import 'package:yt_flow/screens/search/search_screen.dart';
import 'package:yt_flow/services/windows/win_cookie_store.dart';
import 'package:yt_flow/services/windows/win_crypto.dart';
import 'package:yt_flow/services/windows/win_native_bridge.dart';
import 'package:yt_flow/services/windows/win_pro_vault.dart';
import 'package:yt_flow/services/windows/win_storage.dart';
import 'package:yt_flow/screens/history/history_screen.dart';
import 'package:yt_flow/screens/settings/pro_upgrade_screen.dart';
import 'package:yt_flow/screens/settings/referral_screen.dart';
import 'package:yt_flow/screens/settings/settings_screen.dart';
import 'package:yt_flow/screens/shell/main_shell.dart';
import 'package:yt_flow/screens/vault/private_folder_screen.dart';
import 'package:yt_flow/utils/pro_clipboard_helper.dart';
import 'package:yt_flow/widgets/built_in_player_overlay.dart';
import 'package:yt_flow/widgets/download_started_popup.dart';
import 'package:yt_flow/widgets/playlist_sheet.dart';
import 'package:yt_flow/widgets/pro_clipboard_dialog.dart';
import 'package:yt_flow/widgets/upi_qr_card.dart';
import 'package:yt_flow/widgets/url_analyzer_card.dart';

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
      expect(
        DownloadLocationOption.fromKey(null),
        DownloadLocationOption.downloads,
      );
      expect(
        const AppSettings().downloadLocation,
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
    testWidgets('renders 3 top tabs, AppBar Private Vault, Home-first Drawer, Theme Style, and developer website', (tester) async {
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

      // Default Black & White AppBar + 3 Top Tabs (Home, Downloads, Files) + AppBar Private Folder shortcut
      expect(find.byType(NavigationBar), findsNothing);
      final tabBarFinder = find.byType(TabBar);
      expect(tabBarFinder, findsOneWidget);
      expect(find.descendant(of: tabBarFinder, matching: find.byIcon(Icons.home_rounded)), findsOneWidget);
      expect(find.descendant(of: tabBarFinder, matching: find.byIcon(Icons.download_rounded)), findsOneWidget);
      expect(find.descendant(of: tabBarFinder, matching: find.byIcon(Icons.folder_rounded)), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);
      expect(find.text('Your Library Feed'), findsNothing);
      expect(find.text('Quick Download Settings'), findsNothing);

      // Tap Tab 2 (Downloads)
      await tester.tap(find.descendant(of: tabBarFinder, matching: find.byIcon(Icons.download_rounded)));
      await tester.pumpAndSettle();
      expect(find.text('Download Queue Ready'), findsOneWidget);

      // Tap Tab 3 (Files & History)
      await tester.tap(find.descendant(of: tabBarFinder, matching: find.byIcon(Icons.folder_rounded)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Media Files Saved'), findsOneWidget);

      // Open Left Drawer and verify Home sits at the top above Trending & Bookmarks are gone
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(Drawer), matching: find.text('Home')), findsOneWidget);
      expect(find.text('Trending'), findsOneWidget);
      expect(find.text('Gaming trends'), findsOneWidget);
      expect(find.text('Trending music'), findsOneWidget);
      expect(find.text('Bookmarked Playlists'), findsNothing);

      await tester.scrollUntilVisible(
        find.text('Settings'),
        200,
        scrollable: find.descendant(
          of: find.byType(Drawer),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Theme Style'), findsOneWidget);
      expect(find.text('Black & White'), findsOneWidget);
      expect(find.text('NewPipe Red'), findsOneWidget);
      expect(find.text('App Theme'), findsOneWidget);
      expect(find.text('Font Style'), findsOneWidget);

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
      String makeToken(String plan, int expSec, String id, [String? device]) {
        final payloadMap = <String, dynamic>{
          'p': plan,
          'e': expSec,
          'i': 1700000000,
          'id': id,
        };
        if (device != null) {
          payloadMap['d'] = device;
        }
        final payload = base64Url
            .encode(utf8.encode(jsonEncode(payloadMap)))
            .replaceAll('=', '');
        return 'YTF1.$payload.ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789';
      }

      final lifetimeToken = makeToken('l', 0, 'ashish_life', 'YTF-DEVTEST1');
      final wrappedMsg = 'Thanks for supporting YT Flow!\n$lifetimeToken\nEnjoy 4K downloads!';
      expect(ProClipboardHelper.extractProKey(wrappedMsg), lifetimeToken);

      final preview = ProClipboardHelper.peekMetadata(lifetimeToken);
      expect(preview, isNotNull);
      expect(preview!.planLabel, 'Lifetime Plan');
      expect(preview.keyId, 'ashish_life');
      expect(preview.deviceCode, 'YTF-DEVTEST1');
      expect(preview.hasDeviceLock, isTrue);
      expect(preview.matchesDevice('ytf-devtest1'), isTrue);
      expect(preview.matchesDevice('YTF-OTHER999'), isFalse);

      // Free user on matching device gets prompted cleanly
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          wrappedMsg,
          const ProStatus(),
          null,
          currentDeviceCode: 'YTF-DEVTEST1',
        ),
        lifetimeToken,
      );

      // Legacy unlocked key without 'd' is skipped under strict Option 1 lock
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          makeToken('l', 0, 'legacy_01'),
          const ProStatus(),
          null,
          currentDeviceCode: 'YTF-DEVTEST1',
        ),
        isNull,
      );

      // Key generated for another phone is skipped automatically
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          wrappedMsg,
          const ProStatus(),
          null,
          currentDeviceCode: 'YTF-OTHER999',
        ),
        isNull,
      );

      // Dismissed token is skipped
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          wrappedMsg,
          const ProStatus(),
          lifetimeToken,
          currentDeviceCode: 'YTF-DEVTEST1',
        ),
        isNull,
      );

      // Already-active Lifetime user is never interrupted when copying keys for customers
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          makeToken('m', 4000000000, 'buyer_01', 'YTF-DEVTEST1'),
          const ProStatus(isPro: true, planCode: 'l', planLabel: 'Lifetime Pro', keyId: 'ashish_life'),
          null,
          currentDeviceCode: 'YTF-DEVTEST1',
        ),
        isNull,
      );

      // Expired key is skipped automatically
      expect(
        ProClipboardHelper.shouldPromptForClipboardKey(
          makeToken('m', 1577836800, 'old_01', 'YTF-DEVTEST1'),
          const ProStatus(),
          null,
          currentDeviceCode: 'YTF-DEVTEST1',
          nowMs: 1800000000000,
        ),
        isNull,
      );
    });

    testWidgets('ProKeyClipboardDialog activates copied key in 1 tap', (tester) async {
      final payload = base64Url
          .encode(
            utf8.encode(
              jsonEncode({
                'p': 'l',
                'e': 0,
                'i': 1700000000,
                'id': 'k_one_tap',
                'd': 'YTF-DEVTEST1',
              }),
            ),
          )
          .replaceAll('=', '');
      final fakeToken = 'YTF1.$payload.ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789';

      const nativeChannel = MethodChannel('com.ashish.ytflow/native');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'getDeviceReferralCode') {
          return 'YTF-DEVTEST1';
        }
        if (call.method == 'consumePendingProRoute') {
          return false;
        }
        return null;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': 'Here is your Pro key:\n$fakeToken'};
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      SharedPreferences.setMockInitialValues({'ytf_referral_code': 'YTF-DEVTEST1'});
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
      expect(find.text('Device Lock: YTF-DEVTEST1 (1 Device)'), findsOneWidget);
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

      final syncUrl = AppConstants.buildWebsiteSyncUrl('rahul24');
      expect(syncUrl, 'https://itx-ashu-5k.github.io/yt-flow/#sync=YTF-RAHUL24');

      final tgUrl = AppConstants.buildProPaymentTelegramUrl(
        planTitle: 'Yearly',
        priceInr: 199,
        deviceCode: 'YTF-ZEFSU5VM',
        referralCode: 'rahul24',
      );
      expect(tgUrl, contains('https://t.me/Developer_ashish_007?text='));
      expect(Uri.decodeQueryComponent(tgUrl), contains('Device ID: YTF-ZEFSU5VM'));
      expect(Uri.decodeQueryComponent(tgUrl), contains('Referred by: YTF-RAHUL24'));
    });

    testWidgets('ReferralScreen locks device code without Customize option', (tester) async {
      SharedPreferences.setMockInitialValues({
        'ytf_referral_code': 'YTF-DEVLOCK8',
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

      expect(find.text('YTF-DEVLOCK8'), findsOneWidget);
      expect(find.text('Device Locked'), findsOneWidget);
      expect(find.text('Customize'), findsNothing);
      expect(
        find.text('https://itx-ashu-5k.github.io/yt-flow/?ref=YTF-DEVLOCK8'),
        findsOneWidget,
      );
      expect(find.text('Sync Same Link on Website'), findsOneWidget);
      expect(find.text('Share Invite to College / Friends'), findsOneWidget);
    });

    test('AnalyzedPlaylist parses channel Videos and Shorts feeds', () {
      final parsed = AnalyzedPlaylist.fromMap({
        'collectionType': 'channel',
        'title': 'Ashish Dev',
        'url': 'https://www.youtube.com/@ashishdev',
        'uploader': '125.0K subscribers',
        'thumbnailUrl': 'https://i.ytimg.com/avatar.jpg',
        'streamCount': 3,
        'items': [
          {
            'itemType': 'video',
            'title': 'Full Flutter Course',
            'url': 'https://youtube.com/watch?v=v1',
            'uploader': 'Ashish Dev',
            'durationSeconds': 1200,
            'thumbnailUrl': '',
          },
        ],
        'shortsItems': [
          {
            'itemType': 'video',
            'title': 'Quick Tip Short',
            'url': 'https://youtube.com/shorts/s1',
            'uploader': 'Ashish Dev',
            'durationSeconds': 42,
            'thumbnailUrl': '',
          },
        ],
      });

      expect(parsed.isChannel, isTrue);
      expect(parsed.items.length, 1);
      expect(parsed.shortsItems.length, 1);
      expect(parsed.shortsItems.first.title, 'Quick Tip Short');
    });

    testWidgets('PlaylistBatchSheet switches between Channel Videos and Shorts tabs', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      const channel = AnalyzedPlaylist(
        collectionType: 'channel',
        title: 'Tech Creator',
        url: 'https://youtube.com/@techcreator',
        uploader: '50.0K subscribers',
        thumbnailUrl: '',
        streamCount: 2,
        items: [
          MediaListEntry(
            itemType: 'video',
            title: 'Long Tutorial Video',
            url: 'https://youtube.com/watch?v=long1',
            uploader: 'Tech Creator',
            durationSeconds: 900,
            thumbnailUrl: '',
          ),
        ],
        shortsItems: [
          MediaListEntry(
            itemType: 'video',
            title: 'Viral Tech Short',
            url: 'https://youtube.com/shorts/short1',
            uploader: 'Tech Creator',
            durationSeconds: 30,
            thumbnailUrl: '',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
            proProvider.overrideWith(_FakeProNotifier.new),
          ],
          child: const YtFlowApp(
            homeOverride: Scaffold(body: PlaylistBatchSheet(playlist: channel)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Videos (1)'), findsOneWidget);
      expect(find.text('Shorts (1)'), findsOneWidget);
      expect(find.text('Long Tutorial Video'), findsOneWidget);

      await tester.tap(find.text('Shorts (1)'));
      await tester.pumpAndSettle();

      expect(find.text('Viral Tech Short'), findsOneWidget);
    });

    testWidgets('Built-in player launches Landscape Gesture Video and Minimal Music Player with Sleep Timer', (tester) async {
      tester.view.physicalSize = const Size(915, 412);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      const videoItem = DownloadItem(
        id: 'vid-1',
        title: 'Inception Clip 1080p',
        uploader: 'Cinema',
        pageUrl: 'https://youtu.be/v1',
        thumbnailUrl: '',
        mediaKind: 'video',
        format: 'MP4',
        qualityLabel: '1080p',
        resolution: 1080,
        bitrateKbps: 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: 137,
        audioItag: 140,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 5000000,
        totalBytes: 5000000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/downloads/1',
        displayPath: 'Download/YT Flow/Video/Inception.mp4',
        mimeType: 'video/mp4',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000005000,
      );

      const audioItem = DownloadItem(
        id: 'aud-1',
        title: 'Night Drive Lo-Fi',
        uploader: 'Artist',
        pageUrl: 'https://youtu.be/a1',
        thumbnailUrl: '',
        mediaKind: 'audio',
        format: 'MP3',
        qualityLabel: '320 kbps',
        resolution: 0,
        bitrateKbps: 320,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: true,
        videoItag: -1,
        audioItag: 140,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 4000000,
        totalBytes: 4000000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/downloads/2',
        displayPath: 'Download/YT Flow/Music/NightDrive.mp3',
        mimeType: 'audio/mpeg',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000005000,
      );

      final fakePlayer = _FakeMediaPlayerNotifier();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
            proProvider.overrideWith(_FakeProNotifier.new),
            mediaPlayerProvider.overrideWith(() => fakePlayer),
          ],
          child: const YtFlowApp(homeOverride: MainShell()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        MediaPlayerNotifier.isLikelyPortraitVideoUrl(
          'https://www.instagram.com/reel/KRISHNA123/',
        ),
        isTrue,
      );
      expect(
        MediaPlayerNotifier.isLikelyPortraitVideoUrl(
          'https://youtube.com/shorts/AbCd123',
        ),
        isTrue,
      );
      expect(
        MediaPlayerNotifier.isLikelyPortraitVideoUrl('https://youtu.be/v1'),
        isFalse,
      );

      // Open 16:9 Landscape Video -> Launches actual-ratio player + immediate touch-to-hide HUD + 2.5s auto-hide
      await fakePlayer.openItem(
        videoItem,
        [videoItem, audioItem],
        textureId: 7,
        videoWidth: 1920,
        videoHeight: 1080,
      );
      await tester.pump();
      expect(find.byType(BuiltInPlayerOverlay), findsOneWidget);
      expect(fakePlayer.state.isPortraitVideo, isFalse);
      expect(find.text('Inception Clip 1080p'), findsOneWidget);
      expect(find.byTooltip('Back 10s'), findsOneWidget);
      expect(
        find.text('L: Brightness • R: Volume • Slide: Seek • Hold: 2x'),
        findsOneWidget,
      );
      expect(find.textContaining('Ratio:'), findsNothing);
      expect(find.text('Mini 16:9'), findsNothing);

      final landscapeFitted = tester.widget<FittedBox>(
        find.descendant(
          of: find.byType(BuiltInPlayerOverlay),
          matching: find.byWidgetPredicate(
            (w) => w is FittedBox && w.child is SizedBox,
          ),
        ),
      );
      expect(landscapeFitted.fit, BoxFit.contain);
      expect((landscapeFitted.child! as SizedBox).width, 1920);
      expect((landscapeFitted.child! as SizedBox).height, 1080);

      // Single touch on display hides Pause & -10s/+10s controls immediately (0ms)
      await tester.tapAt(const Offset(60, 200));
      await tester.pump();
      expect(find.byTooltip('Back 10s'), findsNothing);
      expect(find.text('Inception Clip 1080p'), findsNothing);

      // Tapping hidden display restores HUD, and 2.5s timer auto-hides it again cleanly
      await tester.tapAt(const Offset(60, 200));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byTooltip('Back 10s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.byTooltip('Back 10s'), findsNothing);

      // Open 9:16 Vertical Reel -> Plays automatically in Portrait 9:16 actual ratio (never cropped to 16:9)
      const reelItem = DownloadItem(
        id: 'vid-reel-1',
        title: 'Krishna Editz Reel',
        uploader: '@creator',
        pageUrl: 'https://www.instagram.com/reel/KRISHNA/',
        thumbnailUrl: '',
        mediaKind: 'video',
        format: 'MP4',
        qualityLabel: '1080p',
        resolution: 1080,
        bitrateKbps: 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 3000000,
        totalBytes: 3000000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/downloads/11',
        displayPath: 'Download/YT Flow/Video/KrishnaReel.mp4',
        mimeType: 'video/mp4',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000005000,
      );
      tester.view.physicalSize = const Size(412, 915);
      await fakePlayer.openItem(
        reelItem,
        [reelItem],
        textureId: 8,
        videoWidth: 1080,
        videoHeight: 1920,
      );
      await tester.pump();
      expect(fakePlayer.state.isPortraitVideo, isTrue);
      expect(fakePlayer.state.nativeAspectRatio, closeTo(9 / 16, 0.01));
      final portraitFitted = tester.widget<FittedBox>(
        find.descendant(
          of: find.byType(BuiltInPlayerOverlay),
          matching: find.byWidgetPredicate(
            (w) => w is FittedBox && w.child is SizedBox,
          ),
        ),
      );
      expect(portraitFitted.fit, BoxFit.contain);
      expect((portraitFitted.child! as SizedBox).width, 1080);
      expect((portraitFitted.child! as SizedBox).height, 1920);

      const imageItem = DownloadItem(
        id: 'img-q-1',
        title: 'Bhojpuri Feel Photo',
        uploader: '@vivek.edits.18',
        pageUrl: 'https://www.instagram.com/p/Q1/',
        thumbnailUrl: '',
        mediaKind: 'image',
        format: 'JPG',
        qualityLabel: 'HD Photo',
        resolution: 0,
        bitrateKbps: 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 256000,
        totalBytes: 256000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/downloads/199',
        displayPath: 'Download/YT Flow/Images/Photo.jpg',
        mimeType: 'image/jpeg',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000002000,
      );

      final secondAudioItem = audioItem.copyWith().toDbMap();
      secondAudioItem['id'] = 'aud-2';
      secondAudioItem['title'] = 'Midnight Rain Lo-Fi';
      secondAudioItem['saved_uri'] = 'content://media/external/audio/88';
      final audioItemTwo = DownloadItem.fromDbMap(secondAudioItem);

      expect(
        MediaPlayerNotifier.filterQueueFor(
          audioItem,
          [videoItem, imageItem, audioItem, audioItemTwo],
        ).map((e) => e.id).toList(),
        ['aud-1', 'aud-2'],
      );
      expect(
        MediaPlayerNotifier.filterQueueFor(
          videoItem,
          [videoItem, imageItem, audioItem],
        ).map((e) => e.id).toList(),
        ['vid-1'],
      );
      expect(
        MediaPlayerNotifier.filterQueueFor(
          imageItem,
          [videoItem, imageItem, audioItem],
        ),
        isEmpty,
      );

      // Switch to portrait and open Audio -> Automatically launches Minimal Music Player + Music-only Queue
      tester.view.physicalSize = const Size(412, 915);
      await fakePlayer.openItem(
        audioItem,
        [videoItem, imageItem, audioItem, audioItemTwo],
      );
      await tester.pump();
      expect(find.text('NOW PLAYING'), findsOneWidget);
      expect(find.text('Night Drive Lo-Fi'), findsNWidgets(2));
      expect(find.text('MP3 • 320 kbps'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Midnight Rain Lo-Fi'),
        150,
        scrollable: find.descendant(
          of: find.byType(BuiltInPlayerOverlay),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pump();
      expect(find.text('Music Library Queue (2)'), findsOneWidget);
      expect(find.text('Midnight Rain Lo-Fi'), findsOneWidget);
      expect(find.text('Bhojpuri Feel Photo'), findsNothing);
      expect(find.text('Inception Clip 1080p'), findsNothing);

      await tester.tap(find.byTooltip('Sleep Timer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 minutes'));
      await tester.pumpAndSettle();
      expect(find.text('Sleep in 15:00'), findsOneWidget);

      // Cancel timer before test disposal cleans up
      fakePlayer.cancelSleepTimer();
      await fakePlayer.close();
      await tester.pumpAndSettle();
    });

    testWidgets('ProUpgradeScreen attaches device lock ID & friend referral code to payment UI', (tester) async {
      SharedPreferences.setMockInitialValues({'ytf_referral_code': 'YTF-ZEFSU5VM'});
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
        find.text('Your Device ID (1-Device Lock)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Your Device ID (1-Device Lock)'), findsOneWidget);
      expect(find.text('YTF-ZEFSU5VM'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text("Friend's Referral Code (Optional)"),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text("Friend's Referral Code (Optional)"), findsOneWidget);
    });

    test('detects Instagram and Facebook URLs and parses photo/carousel posts', () {
      expect(
        Formatters.looksLikeSupportedUrl('https://www.instagram.com/reel/AbCd123/'),
        isTrue,
      );
      expect(
        Formatters.looksLikeSocialUrl('https://fb.watch/xyz987/'),
        isTrue,
      );
      expect(
        Formatters.looksLikeSocialUrl('https://youtu.be/dQw4w9WgXcQ'),
        isFalse,
      );
      expect(
        Formatters.platformLabel('instagram', 'reel'),
        'Instagram Reel',
      );
      expect(
        Formatters.platformLabel('facebook', 'photo'),
        'Facebook Photo',
      );

      final photoPost = AnalyzedVideo.fromMap({
        'id': 'ig_P1',
        'platform': 'instagram',
        'mediaSubType': 'photo',
        'title': 'Sunset View',
        'url': 'https://www.instagram.com/p/P1/',
        'uploader': '@traveler',
        'durationSeconds': 0,
        'thumbnailUrl': 'https://scontent.cdninstagram.com/v/p1.jpg',
        'postItems': [
          {
            'index': 0,
            'mediaKind': 'image',
            'title': 'Sunset View',
            'url': 'https://scontent.cdninstagram.com/v/p1.jpg',
            'thumbnailUrl': 'https://scontent.cdninstagram.com/v/p1.jpg',
            'width': 1080,
            'height': 1350,
            'resolution': 1350,
            'format': 'JPG',
            'qualityLabel': '1080×1350 Photo',
          },
        ],
      });
      expect(photoPost.isSocialMedia, isTrue);
      expect(photoPost.isPhotoOnly, isTrue);
      expect(photoPost.isCarousel, isFalse);

      final carouselPost = AnalyzedVideo.fromMap({
        'id': 'ig_Car1',
        'platform': 'instagram',
        'mediaSubType': 'carousel',
        'title': 'Trip Dump',
        'url': 'https://www.instagram.com/p/Car1/',
        'uploader': '@traveler',
        'durationSeconds': 0,
        'thumbnailUrl': 'https://scontent.cdninstagram.com/v/c1.jpg',
        'postItems': [
          {
            'index': 0,
            'mediaKind': 'image',
            'url': 'https://scontent.cdninstagram.com/v/c1.jpg',
            'format': 'JPG',
            'qualityLabel': 'HD Photo',
          },
          {
            'index': 1,
            'mediaKind': 'video',
            'url': 'https://scontent.cdninstagram.com/v/c2.mp4',
            'format': 'MP4',
            'qualityLabel': '720p HD',
            'resolution': 720,
          },
        ],
      });
      expect(carouselPost.isCarousel, isTrue);
      expect(carouselPost.postItems.length, 2);
      expect(carouselPost.postItems.first.isImage, isTrue);
      expect(carouselPost.postItems.last.isVideo, isTrue);

      const imageDownload = DownloadItem(
        id: 'img-1',
        title: 'IG Photo',
        uploader: '@traveler',
        pageUrl: 'https://www.instagram.com/p/P1/',
        thumbnailUrl: 'https://scontent.cdninstagram.com/v/p1.jpg',
        mediaKind: 'image',
        format: 'JPG',
        qualityLabel: 'HD Photo',
        resolution: 0,
        bitrateKbps: 0,
        videoUrl: 'https://scontent.cdninstagram.com/v/p1.jpg',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 256000,
        totalBytes: 256000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/downloads/99',
        displayPath: 'Download/YT Flow/Images/IG Photo.jpg',
        mimeType: 'image/jpeg',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000002000,
      );
      expect(imageDownload.isImage, isTrue);
      expect(DownloadItem.fromDbMap(imageDownload.toDbMap()).isImage, isTrue);
      expect(
        DownloadLocationOption.downloads.subtitle,
        contains('Images'),
      );
    });

    test('isolates private downloads in DB roundtrip, duplicate signature & media queue', () {
      const publicSong = DownloadItem(
        id: 'pub-a1',
        title: 'Public Track',
        uploader: 'Artist',
        pageUrl: 'https://youtu.be/sameUrl',
        thumbnailUrl: '',
        mediaKind: 'audio',
        format: 'MP3',
        qualityLabel: '192 kbps',
        resolution: 0,
        bitrateKbps: 192,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: true,
        videoItag: -1,
        audioItag: 140,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 2048,
        totalBytes: 2048,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/audio/10',
        displayPath: 'Music/YT Flow/Public Track.mp3',
        mimeType: 'audio/mpeg',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000001000,
        isPrivate: false,
      );
      final privateSong = DownloadItem.fromDbMap({
        ...publicSong.copyWith(isPrivate: true).toDbMap(),
        'id': 'priv-a1',
        'title': 'Secret Track',
        'saved_uri': '/data/data/com.ashish.ytflow/files/private_vault/audio/secret.mp3',
        'display_path': 'Private Folder',
      });

      expect(privateSong.isPrivate, isTrue);
      expect(publicSong.isPrivate, isFalse);
      expect(privateSong.duplicateSignature, isNot(publicSong.duplicateSignature));

      final publicPool =
          MediaPlayerNotifier.filterQueueFor(publicSong, [publicSong, privateSong]);
      expect(publicPool.map((e) => e.id).toList(), ['pub-a1']);

      final privatePool =
          MediaPlayerNotifier.filterQueueFor(privateSong, [publicSong, privateSong]);
      expect(privatePool.map((e) => e.id).toList(), ['priv-a1']);
    });

    testWidgets('HistoryScreen hides private files and shows top-right Private Folder lock button', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      const publicVideo = DownloadItem(
        id: 'pub-v1',
        title: 'Public Tutorial Video',
        uploader: 'Tech Channel',
        pageUrl: 'https://youtu.be/pub1',
        thumbnailUrl: '',
        mediaKind: 'video',
        format: 'MP4',
        qualityLabel: '720p',
        resolution: 720,
        bitrateKbps: 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: true,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 4000,
        totalBytes: 4000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/video/1',
        displayPath: 'Download/YT Flow/Video/pub.mp4',
        mimeType: 'video/mp4',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000001000,
        isPrivate: false,
      );
      final privateVideo = DownloadItem.fromDbMap({
        ...publicVideo.copyWith(isPrivate: true).toDbMap(),
        'id': 'priv-v1',
        'title': 'Hidden Secret Reel',
        'display_path': 'Private Folder',
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(
              () => _SeededDownloadsNotifier([publicVideo, privateVideo]),
            ),
          ],
          child: const YtFlowApp(homeOverride: Scaffold(body: HistoryScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Private Folder'), findsOneWidget);
      expect(find.text('Public Tutorial Video'), findsOneWidget);
      expect(find.text('Hide'), findsOneWidget);
      expect(find.text('Hidden Secret Reel'), findsNothing);
    });

    testWidgets('PrivateFolderScreen enforces 4-digit PIN lock without Screen Lock reset and allows hiding phone media', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      const privateItem = DownloadItem(
        id: 'priv-v2',
        title: 'My Secret Reel',
        uploader: '@creator',
        pageUrl: 'https://www.instagram.com/reel/Sec1/',
        thumbnailUrl: '',
        mediaKind: 'video',
        format: 'MP4',
        qualityLabel: '720p',
        resolution: 720,
        bitrateKbps: 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 5000,
        totalBytes: 5000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: '/data/user/0/com.ashish.ytflow/files/private_vault/videos/v.mp4',
        displayPath: 'Private Folder',
        mimeType: 'video/mp4',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000001000,
        isPrivate: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(
              () => _SeededDownloadsNotifier([privateItem]),
            ),
            privateVaultProvider.overrideWith(_FakePrivateVaultNotifier.new),
            mediaPlayerProvider.overrideWith(_FakeMediaPlayerNotifier.new),
          ],
          child: const YtFlowApp(homeOverride: PrivateFolderScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Enter 4-Digit PIN'), findsOneWidget);
      expect(find.text('My Secret Reel'), findsNothing);

      // Verify Forgot / Reset PIN modal removed Use Phone Screen Lock and retains Question + Wipe
      final forgotFinder = find.text('Forgot or Reset PIN?');
      await tester.ensureVisible(forgotFinder);
      await tester.tap(forgotFinder);
      await tester.pumpAndSettle();
      expect(find.text('Use Phone Screen Lock'), findsNothing);
      expect(find.text('Answer Security Question'), findsOneWidget);
      expect(find.text('Wipe Private Folder & Reset PIN'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Enter 4-digit PIN 2580 via keypad
      for (final d in ['2', '5', '8', '0']) {
        final keyFinder = find.byKey(Key('vault_key_$d'));
        await tester.ensureVisible(keyFinder);
        await tester.tap(keyFinder);
      }
      await tester.pumpAndSettle();

      expect(find.text('My Secret Reel'), findsOneWidget);
      expect(find.text('1 Private Item'), findsOneWidget);
      expect(find.byTooltip('Hide from Phone Storage'), findsOneWidget);
      expect(find.byTooltip('Lock Private Folder'), findsOneWidget);
    });

    testWidgets('pruneMissingPublicDownloads auto-removes Gallery/FileManager deletions & movePublicItemToPrivate hides files', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const channel = MethodChannel('com.ashish.ytflow/native');

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'findMissingFiles':
            return <String>['pub-deleted'];
          case 'vaultMoveToPrivate':
            return {
              'savedUri': '/data/user/0/com.ashish.ytflow/files/private_vault/videos/moved.mp4',
              'displayPath': 'Private Folder',
              'fileSize': 4096,
            };
          default:
            return null;
        }
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      const deletedPublic = DownloadItem(
        id: 'pub-deleted',
        title: 'Deleted From Gallery',
        uploader: 'Creator',
        pageUrl: 'https://youtu.be/del1',
        thumbnailUrl: '',
        mediaKind: 'video',
        format: 'MP4',
        qualityLabel: '720p',
        resolution: 720,
        bitrateKbps: 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 4000,
        totalBytes: 4000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/video/deleted',
        displayPath: 'Download/YT Flow/Video/del.mp4',
        mimeType: 'video/mp4',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000001000,
        isPrivate: false,
      );
      final keptPublic = DownloadItem.fromDbMap({
        ...deletedPublic.toDbMap(),
        'id': 'pub-kept',
        'title': 'Still On Phone',
        'saved_uri': 'content://media/external/video/kept',
      });
      final privateFile = DownloadItem.fromDbMap({
        ...deletedPublic.copyWith(isPrivate: true).toDbMap(),
        'id': 'priv-keep',
        'title': 'Private Vault File',
        'saved_uri': '/data/user/0/com.ashish.ytflow/files/private_vault/videos/p.mp4',
        'display_path': 'Private Folder',
      });

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(
              () => _SeededDownloadsNotifier([deletedPublic, keptPublic, privateFile]),
            ),
          ],
          child: Builder(
            builder: (ctx) {
              container = ProviderScope.containerOf(ctx);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pump();

      final removed =
          await container.read(downloadsProvider.notifier).pruneMissingPublicDownloads();
      expect(removed, ['pub-deleted']);
      final afterPrune = container.read(downloadsProvider);
      expect(afterPrune.map((e) => e.id).toList(), ['pub-kept', 'priv-keep']);

      await container.read(downloadsProvider.notifier).movePublicItemToPrivate(keptPublic);
      final moved = container.read(downloadsProvider).firstWhere((e) => e.id == 'pub-kept');
      expect(moved.isPrivate, isTrue);
      expect(moved.displayPath, 'Private Folder');
      expect(moved.savedUri, contains('private_vault'));
    });

    testWidgets('UrlAnalyzerCard has no Browser button and auto-analyzes YouTube/IG/FB links on paste', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final analyzedUrls = <String>[];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
          ],
          child: YtFlowApp(
            homeOverride: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: UrlAnalyzerCard(
                  initialText: '',
                  isLoading: false,
                  onAnalyze: analyzedUrls.add,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.public_rounded), findsNothing);

      await tester.enterText(
        find.byType(TextField),
        'https://youtube.com/post/Ugkx12345678',
      );
      await tester.pump();
      expect(analyzedUrls, ['https://youtube.com/post/Ugkx12345678']);

      expect(Formatters.platformLabel('youtube', 'carousel'), 'YouTube Post');
      expect(Formatters.platformLabel('youtube', 'photo'), 'YouTube Photo');
    });

    testWidgets('SettingsScreen updates Simultaneous Downloads to Unlimited', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
          ],
          child: const YtFlowApp(homeOverride: Scaffold(body: SettingsScreen())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Simultaneous Downloads'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Simultaneous Downloads'), findsOneWidget);
      expect(find.text('3 files at once'), findsOneWidget);

      await tester.tap(find.text('Simultaneous Downloads'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Unlimited (All at once)'));
      await tester.tap(find.text('Unlimited (All at once)'));
      await tester.pumpAndSettle();

      expect(find.text('Unlimited (All at once)'), findsOneWidget);
      expect(prefs.getInt('ytf_max_concurrent_downloads'), 0);
    });

    testWidgets('showDownloadStartedPopup appears and auto-dismisses after ~1s', (
      tester,
    ) async {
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
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showDownloadStartedPopup(
                    ctx,
                    title: 'Sample Audio Track',
                  ),
                  child: const Text('Trigger Popup'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger Popup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Download Started'), findsOneWidget);
      expect(find.text('Sample Audio Track'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 950));
      await tester.pumpAndSettle();

      expect(find.text('Download Started'), findsNothing);
    });

    test('Formatters.extractErrorMessage cleanly unwraps PlatformException and rejects null)', () {
      expect(
        Formatters.extractErrorMessage(
          PlatformException(
            code: 'ANALYZE_ERROR',
            message: 'YouTube temporarily restricted this video.',
          ),
          'Fallback message',
        ),
        'YouTube temporarily restricted this video.',
      );

      expect(
        Formatters.extractErrorMessage(
          PlatformException(code: 'ANALYZE_ERROR', message: null),
          'Fallback message',
        ),
        'Fallback message',
      );

      expect(
        Formatters.extractErrorMessage(
          'PlatformException(ANALYZE_ERROR, null, null, null)',
          'Fallback message',
        ),
        'Fallback message',
      );
    });

    testWidgets('UrlAnalyzerCard renders Search History and triggers re-search on tap', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final queries = <String>[];
      var cleared = false;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
          ],
          child: YtFlowApp(
            homeOverride: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: UrlAnalyzerCard(
                  initialText: '',
                  isLoading: false,
                  searchHistory: const ['oggy hindi', 'lofi chill beats'],
                  onAnalyze: queries.add,
                  onClearHistory: () => cleared = true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Search History'), findsOneWidget);
      expect(find.text('oggy hindi'), findsOneWidget);
      expect(find.text('lofi chill beats'), findsOneWidget);

      await tester.tap(find.text('oggy hindi'));
      await tester.pump();
      expect(queries, ['oggy hindi']);

      await tester.tap(find.text('Clear all'));
      await tester.pump();
      expect(cleared, isTrue);
    });

    testWidgets('Files tab organizes downloaded Videos, Music with Play All, and Photos grid', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      const baseItem = DownloadItem(
        id: 'v-cat',
        title: 'YouTube Video Sample',
        uploader: 'Tech Creator',
        pageUrl: 'https://youtu.be/v1',
        thumbnailUrl: '',
        mediaKind: 'video',
        format: 'MP4',
        qualityLabel: '1080p',
        resolution: 1080,
        bitrateKbps: 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: true,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 12000000,
        totalBytes: 12000000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/video/10',
        displayPath: 'Download/YT Flow/Video/v.mp4',
        mimeType: 'video/mp4',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000001000,
      );
      const songItem = DownloadItem(
        id: 'm-cat',
        title: 'Midnight Song',
        uploader: 'Tech Creator',
        pageUrl: 'https://youtu.be/v1',
        thumbnailUrl: '',
        mediaKind: 'audio',
        format: 'MP3',
        qualityLabel: '320 kbps',
        resolution: 0,
        bitrateKbps: 320,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 5000000,
        totalBytes: 5000000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: 'content://media/external/audio/11',
        displayPath: 'Download/YT Flow/Music/m.mp3',
        mimeType: 'audio/mpeg',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000001000,
      );
      const photoItem = DownloadItem(
        id: 'p-cat',
        title: 'Instagram Carousel Photo',
        uploader: '@creator',
        pageUrl: 'https://instagram.com/p/abc',
        thumbnailUrl: '',
        mediaKind: 'image',
        format: 'JPG',
        qualityLabel: 'HD',
        resolution: 0,
        bitrateKbps: 0,
        videoUrl: '',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 800000,
        totalBytes: 800000,
        speedBps: 0,
        phaseText: 'Completed',
        savedUri: '',
        displayPath: 'Download/YT Flow/Images/p.jpg',
        mimeType: 'image/jpeg',
        errorMessage: '',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000001000,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(
              () => _SeededDownloadsNotifier([baseItem, songItem, photoItem]),
            ),
          ],
          child: const YtFlowApp(homeOverride: Scaffold(body: FilesScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Files'), findsOneWidget);
      expect(find.text('Videos (1)'), findsAtLeastNWidgets(1));
      expect(find.text('Music (1)'), findsAtLeastNWidgets(1));
      expect(find.text('Photos (1)'), findsAtLeastNWidgets(1));
      expect(find.text('YouTube Video Sample'), findsOneWidget);

      await tester.tap(find.text('Music (1)').first);
      await tester.pumpAndSettle();
      expect(find.text('Play All'), findsOneWidget);
      expect(find.text('Midnight Song'), findsOneWidget);
      expect(find.text('YouTube Video Sample'), findsNothing);

      await tester.tap(find.text('Photos (1)').first);
      await tester.pumpAndSettle();
      expect(find.text('Instagram Carousel Photo'), findsOneWidget);
      expect(find.text('Midnight Song'), findsNothing);
    });

    test('WinCrypto SHA-256, PBKDF2, and ECDSA P-256 verification match NIST/RFC vectors', () {
      // SHA-256("abc") NIST FIPS 180-4 test vector
      final shaHex = WinCrypto.sha256(utf8.encode('abc'))
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      expect(
        shaHex,
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );

      // RFC 6070 PBKDF2-HMAC-SHA256 vector (password="password", salt="salt", c=1, dkLen=32)
      final pbkdfHex = WinCrypto.pbkdf2HmacSha256(
        password: 'password',
        salt: utf8.encode('salt'),
        iterations: 1,
        dkLen: 32,
      ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      expect(
        pbkdfHex,
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );

      // NIST P-256 SPKI ECDSA verify (valid vs tampered message)
      const pubB64 =
          'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEgCRfd5q/uqC0YzE1/AyHJOf2MR1Q0LzvOaqsRNlhTrlCwes19/kF/PXa6Km5e4EJnuBZbO2PheKBdl5aNv866w==';
      const sigB64 =
          'MEYCIQDKarRxEMCYspBwZkjggcQxp2HPuAv/ECjtppbbdSO6XQIhAJRZzB4Ago6lsA3gDF+CH2nRMzED9vlrb5jb3s+yC/nF';
      expect(
        WinCrypto.verifyEcdsaP256Spki(
          spkiPublicKeyBase64: pubB64,
          messageBytes: utf8.encode('YTF1.testpayload'),
          derSignature: base64Decode(sigB64),
        ),
        isTrue,
      );
      expect(
        WinCrypto.verifyEcdsaP256Spki(
          spkiPublicKeyBase64: pubB64,
          messageBytes: utf8.encode('YTF1.tampered'),
          derSignature: base64Decode(sigB64),
        ),
        isFalse,
      );
    });

    testWidgets('NewPipeSearchScreen displays Search History on Mobile and Wide Desktop shows Left Sidebar Rail', (tester) async {
      SharedPreferences.setMockInitialValues({
        'ytf_search_history_v1': jsonEncode(['lofi chill beats', 'https://youtu.be/dQw4w9WgXcQ']),
      });
      final prefs = await SharedPreferences.getInstance();

      // 1. Mobile width: NewPipe Red AppBar + Search button opens NewPipeSearchScreen with history
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
            privateVaultProvider.overrideWith(_FakePrivateVaultNotifier.new),
            mediaPlayerProvider.overrideWith(_FakeMediaPlayerNotifier.new),
            proProvider.overrideWith(_FakeProNotifier.new),
          ],
          child: const YtFlowApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.search_rounded).first);
      await tester.pumpAndSettle();
      expect(find.byType(NewPipeSearchScreen), findsOneWidget);
      // B&W Light default AppBar uses visible dark headerFg instead of white-on-white text
      final searchField = tester.widget<TextField>(find.byType(TextField));
      expect(searchField.style?.color, isNot(const Color(0xFFFFFFFF)));
      expect(find.text('lofi chill beats'), findsOneWidget);
      expect(find.byIcon(Icons.north_west_rounded), findsNWidgets(2));

      // Navigate back cleanly
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      // 2. Desktop wide window (1280x800): Persistent Left Sidebar Rail renders all categories & compact top bar
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsAtLeastNWidgets(1));
      expect(find.text('Downloads'), findsOneWidget);
      expect(find.text('History & Files'), findsOneWidget);
      expect(find.text('Trending movies'), findsOneWidget);
      expect(find.text('Live'), findsAtLeastNWidgets(1));
      expect(find.text('Private Folder'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      // Unfocused compactDesktopBar must not expand inline search history inside the top bar
      expect(find.text('Search History'), findsNothing);
    });

    testWidgets('Double-tapping Home tab clears search results and returns to clean Home feed', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
            privateVaultProvider.overrideWith(_FakePrivateVaultNotifier.new),
            mediaPlayerProvider.overrideWith(_FakeMediaPlayerNotifier.new),
            proProvider.overrideWith(_FakeProNotifier.new),
            analyzerProvider.overrideWith(_SeededSearchAnalyzerNotifier.new),
          ],
          child: const YtFlowApp(),
        ),
      );
      await tester.pumpAndSettle();

      final homeTabIcon = find.descendant(
        of: find.byType(TabBar),
        matching: find.byIcon(Icons.home_rounded),
      );

      // Initially showing seeded YouTube search result
      expect(find.text('Results for "oggy hindi"'), findsOneWidget);
      expect(find.text('Oggy Search Clip'), findsOneWidget);

      // Single tap on already-selected Tab 0 keeps search results
      await tester.tap(homeTabIcon);
      await tester.pumpAndSettle();
      expect(find.text('Results for "oggy hindi"'), findsOneWidget);

      // Quick second tap (double-tap Tab 0) clears search and returns to clean Home feed
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(homeTabIcon);
      await tester.pumpAndSettle();

      expect(find.text('Results for "oggy hindi"'), findsNothing);
      expect(find.text('Oggy Search Clip'), findsNothing);
      expect(find.text('Your Library Feed'), findsNothing);
      expect(find.text('Ready to Stream & Save'), findsOneWidget);
    });

    test('WinNativeBridge.parseUpdateManifestMap maps Windows setup URL & changelog for AppUpdateInfo', () {
      final parsed = WinNativeBridge.parseUpdateManifestMap({
        'latestVersion': '9.9.9',
        'versionCode': 99999,
        'releaseNotes': 'Windows auto-updater fixed.',
        'windows': {
          'version': '9.9.9',
          'setup': 'https://example.com/YT-Flow-v9.9.9-windows-x64-setup.exe',
        },
      });
      final info = AppUpdateInfo.fromMap(parsed);
      expect(info.shouldPrompt(ignoredVersionCode: 0), isTrue);
      expect(
        info.apkUrl,
        'https://example.com/YT-Flow-v9.9.9-windows-x64-setup.exe',
      );
      expect(info.changelog, 'Windows auto-updater fixed.');
      expect(info.currentVersion, AppConstants.appVersion);
    });

    test('WinCookieStore converts HTTP cookie headers and Netscape cookies.txt cleanly', () {
      final headerParsed = WinCookieStore.parseToNetscape(
        'Cookie: sessionid=abc123; csrftoken=xyz789',
        defaultDomain: 'instagram.com',
      );
      expect(headerParsed.count, 2);
      expect(headerParsed.domains, ['instagram.com']);
      expect(headerParsed.netscapeContent, contains('.instagram.com\tTRUE\t/\tTRUE'));
      expect(headerParsed.netscapeContent, contains('sessionid\tabc123'));

      final netscapeParsed = WinCookieStore.parseToNetscape(
        '# Netscape HTTP Cookie File\n.facebook.com\tTRUE\t/\tTRUE\t1900000000\tc_user\t10001\n',
      );
      expect(netscapeParsed.count, 1);
      expect(netscapeParsed.domains, ['facebook.com']);
    });

    test('WinProVault handles 4-digit PIN setup, wrong-attempt counter, and security question recovery', () async {
      final tempDir = Directory.systemTemp.createTempSync('ytflow_vault_test_');
      WinStorage.setAppDataDirForTesting(tempDir);
      addTearDown(() {
        WinStorage.setAppDataDirForTesting(null);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final initial = await WinProVault.vaultGetStatus();
      expect(initial['hasPin'], isFalse);

      final setup = await WinProVault.vaultSetupPin(
        pin: '2580',
        question: 'Favorite color?',
        answer: 'Blue',
      );
      expect(setup['ok'], isTrue);

      final okVerify = await WinProVault.vaultVerifyPin('2580');
      expect(okVerify['ok'], isTrue);

      final wrongVerify = await WinProVault.vaultVerifyPin('1111');
      expect(wrongVerify['ok'], isFalse);
      expect(wrongVerify['remainingAttempts'], WinProVault.maxFailedAttempts - 1);

      final badRecovery = await WinProVault.vaultResetWithSecurityAnswer(
        answer: 'Green',
        newPin: '4321',
      );
      expect(badRecovery['ok'], isFalse);

      final goodRecovery = await WinProVault.vaultResetWithSecurityAnswer(
        answer: 'blue',
        newPin: '4321',
      );
      expect(goodRecovery['ok'], isTrue);

      final newVerify = await WinProVault.vaultVerifyPin('4321');
      expect(newVerify['ok'], isTrue);
    });

    testWidgets('DownloadsScreen displays Files label and batch queue controls', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const now = 1700000000000;

      DownloadItem makeItem(String id, DownloadStatus status) => DownloadItem(
            id: id,
            title: 'Item $id',
            uploader: 'Creator',
            pageUrl: 'https://youtu.be/$id',
            thumbnailUrl: '',
            mediaKind: 'video',
            format: 'MP4',
            qualityLabel: '720p',
            resolution: 720,
            bitrateKbps: 0,
            videoUrl: '',
            audioUrl: '',
            needsMuxing: false,
            needsTranscode: false,
            videoItag: 18,
            audioItag: -1,
            status: status,
            progress: status == DownloadStatus.completed ? 1.0 : 0.4,
            downloadedBytes: 400,
            totalBytes: 1000,
            speedBps: 0,
            phaseText: status.name,
            savedUri: '',
            displayPath: '',
            mimeType: 'video/mp4',
            errorMessage: '',
            createdAtMs: now,
            updatedAtMs: now,
          );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(
              () => _SeededDownloadsNotifier([
                makeItem('active1', DownloadStatus.downloading),
                makeItem('paused1', DownloadStatus.paused),
                makeItem('failed1', DownloadStatus.failed),
                makeItem('done1', DownloadStatus.completed),
              ]),
            ),
          ],
          child: const YtFlowApp(homeOverride: Scaffold(body: DownloadsScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Files (1)'), findsOneWidget);
      expect(find.text('History (1)'), findsNothing);
      expect(find.text('Pause All (1)'), findsOneWidget);
      expect(find.text('Resume All (1)'), findsOneWidget);
      expect(find.text('Retry Failed (1)'), findsOneWidget);
    });

    testWidgets('UrlAnalyzerCard renders single clean search pill without redundant bottom buttons', (tester) async {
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
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: UrlAnalyzerCard(
                  initialText: '',
                  isLoading: false,
                  onAnalyze: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Search / Fetch'), findsNothing);
      expect(find.text('Paste Link'), findsNothing);
      expect(find.byIcon(Icons.search_rounded), findsOneWidget);
      expect(find.byIcon(Icons.content_paste_rounded), findsOneWidget);
    });

    test('Dual Theme Style defaults to Black & White and provides high-contrast accents', () {
      const defaults = AppSettings();
      expect(defaults.themeStyle, AppThemeStyle.blackWhite);
      expect(AppThemeStyle.fromKey(null), AppThemeStyle.blackWhite);
      expect(AppThemeStyle.fromKey('newpipe_red'), AppThemeStyle.newPipeRed);

      final bwLight = YtFlowColors.blackWhiteLight();
      final bwDark = YtFlowColors.blackWhiteDark();
      final redLight = YtFlowColors.newPipeRedLight();
      final redDark = YtFlowColors.newPipeRedDark();

      expect(bwLight.headerBg, const Color(0xFFFFFFFF));
      expect(bwLight.accent, const Color(0xFF111111));
      expect(bwLight.accentForeground, const Color(0xFFFFFFFF));
      expect(bwDark.headerBg, const Color(0xFF141416));
      expect(bwDark.accentForeground, isNot(bwDark.accent));
      expect(redLight.headerBg, isNot(bwLight.headerBg));
      expect(redDark.accent, isNot(bwDark.accent));

      final lightTheme = AppTheme.light(style: AppThemeStyle.blackWhite);
      final redTheme = AppTheme.dark(style: AppThemeStyle.newPipeRed);
      expect(lightTheme.extension<YtFlowColors>()!.headerBg, bwLight.headerBg);
      expect(redTheme.extension<YtFlowColors>()!.accent, redDark.accent);
    });

    test('resolveOnlinePlayableUrl selects combined progressive video or HTTPS audio stream cleanly', () {
      const vid = AnalyzedVideo(
        id: 'abc123',
        title: 'Stream Demo',
        url: 'https://youtu.be/abc123',
        uploader: 'YT Flow',
        durationSeconds: 180,
        thumbnailUrl: '',
        viewCount: 1000,
        videoOptions: [
          VideoStreamOption(
            resolution: 1080,
            qualityLabel: '1080p',
            format: 'MP4',
            codec: 'avc1',
            fps: 60,
            bitrateBps: 4000000,
            estimatedBytes: 90000000,
            isEstimatedSize: false,
            needsMuxing: true,
            videoUrl: 'https://example.com/1080_video_only.mp4',
            audioUrl: 'https://example.com/audio.m4a',
            videoItag: 137,
            audioItag: 140,
          ),
          VideoStreamOption(
            resolution: 720,
            qualityLabel: '720p',
            format: 'MP4',
            codec: 'avc1',
            fps: 30,
            bitrateBps: 1800000,
            estimatedBytes: 40000000,
            isEstimatedSize: false,
            needsMuxing: false,
            videoUrl: 'https://example.com/720_progressive.mp4',
            audioUrl: '',
            videoItag: 22,
            audioItag: -1,
          ),
        ],
        audioOptions: [
          AudioStreamOption(
            format: 'M4A',
            bitrateKbps: 128,
            qualityLabel: '128 kbps',
            codec: 'aac',
            estimatedBytes: 3000000,
            isEstimatedSize: false,
            needsTranscode: false,
            audioUrl: 'https://example.com/audio.m4a',
            audioItag: 140,
            sourceMime: 'audio/mp4',
          ),
        ],
      );

      expect(
        MediaPlayerNotifier.resolveOnlinePlayableUrl(
          vid,
          audioOnly: false,
          preferredVideo: vid.videoOptions.first,
        ),
        'https://example.com/720_progressive.mp4',
      );
      expect(
        MediaPlayerNotifier.resolveOnlinePlayableUrl(
          vid,
          audioOnly: true,
          preferredAudio: vid.audioOptions.first,
        ),
        'https://example.com/audio.m4a',
      );

      // Dedicated progressive streamUrl takes priority even when all videoOptions are adaptive
      const adaptiveWithProg = AnalyzedVideo(
        id: 'xyz789',
        title: 'YouTube Video',
        url: 'https://youtu.be/xyz789',
        uploader: 'Creator',
        durationSeconds: 120,
        thumbnailUrl: '',
        viewCount: 500,
        streamUrl: 'https://example.com/360_itag18.mp4',
        description: 'Official video description',
        relatedVideos: [
          MediaListEntry(
            itemType: 'video',
            title: 'Up Next Video',
            url: 'https://youtu.be/next1',
            uploader: 'Next Creator',
            durationSeconds: 95,
            thumbnailUrl: '',
          ),
        ],
        videoOptions: [
          VideoStreamOption(
            resolution: 360,
            qualityLabel: '360p',
            format: 'MP4',
            codec: 'avc1',
            fps: 30,
            bitrateBps: 600000,
            estimatedBytes: 9000000,
            isEstimatedSize: false,
            needsMuxing: true,
            videoUrl: 'https://example.com/360_video_only.mp4',
            audioUrl: 'https://example.com/audio.m4a',
            videoItag: 134,
            audioItag: 140,
          ),
        ],
        audioOptions: [],
      );
      expect(
        MediaPlayerNotifier.resolveOnlinePlayableUrl(
          adaptiveWithProg,
          audioOnly: false,
          preferredVideo: adaptiveWithProg.videoOptions.first,
        ),
        'https://example.com/360_itag18.mp4',
      );
      expect(adaptiveWithProg.description, 'Official video description');
      expect(adaptiveWithProg.relatedVideos.single.title, 'Up Next Video');
      expect(const AppSettings().kioskRegion, 'IN');
    });

    testWidgets('BuiltInPlayerOverlay renders stream error with Retry/Close even when textureId is allocated', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const sample = DownloadItem(
        id: 'stream_test',
        title: 'Online Video',
        uploader: 'YT Flow',
        pageUrl: 'https://youtu.be/abc123',
        thumbnailUrl: '',
        mediaKind: 'video',
        format: 'MP4',
        qualityLabel: 'Online Stream',
        resolution: 360,
        bitrateKbps: 0,
        videoUrl: 'https://example.com/stream.mp4',
        audioUrl: '',
        needsMuxing: false,
        needsTranscode: false,
        videoItag: -1,
        audioItag: -1,
        status: DownloadStatus.completed,
        progress: 1.0,
        downloadedBytes: 0,
        totalBytes: 0,
        speedBps: 0,
        phaseText: 'Streaming',
        savedUri: 'https://example.com/stream.mp4',
        displayPath: 'Online Stream',
        mimeType: 'video/mp4',
        errorMessage: '',
        createdAtMs: 1,
        updatedAtMs: 1,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsProvider.overrideWith(_FakeDownloadsNotifier.new),
            mediaPlayerProvider.overrideWith(
              () => _SeededErrorPlayerNotifier(
                MediaPlayerState(
                  currentItem: sample,
                  displayMode: PlayerDisplayMode.fullscreen,
                  textureId: 42,
                  errorMessage: 'Stream failed with HTTP 403.',
                ),
              ),
            ),
          ],
          child: const YtFlowApp(
            homeOverride: Scaffold(
              body: Stack(children: [BuiltInPlayerOverlay()]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Stream failed with HTTP 403.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
    });
  });
}

class _SeededErrorPlayerNotifier extends MediaPlayerNotifier {
  final MediaPlayerState seed;
  _SeededErrorPlayerNotifier(this.seed);

  @override
  MediaPlayerState build() => seed;
}

class _SeededSearchAnalyzerNotifier extends AnalyzerNotifier {
  @override
  Future<void> loadKioskFeed(
    String kioskId, {
    bool resetSearchAndVideo = true,
    String? regionOverride,
  }) async {}
  @override
  AnalyzerState build() {
    return const AnalyzerState(
      inputText: 'oggy hindi',
      searchQuery: 'oggy hindi',
      searchResults: [
        MediaListEntry(
          itemType: 'video',
          title: 'Oggy Search Clip',
          url: 'https://youtu.be/dQw4w9WgXcQ',
          uploader: 'Oggy Hindi',
          durationSeconds: 320,
          thumbnailUrl: '',
          viewCount: 120000,
          streamCount: 0,
        ),
      ],
    );
  }
}

class _SeededDownloadsNotifier extends DownloadsNotifier {
  final List<DownloadItem> seed;
  _SeededDownloadsNotifier(this.seed);

  @override
  List<DownloadItem> build() => seed;

  @override
  Future<void> persistDownloadRecord(DownloadItem item) async {}

  @override
  Future<void> deleteDownloadRecord(String id) async {}
}

class _FakePrivateVaultNotifier extends PrivateVaultNotifier {
  @override
  PrivateVaultStatus build() {
    return const PrivateVaultStatus(
      hasPin: true,
      hasSecurityQuestion: true,
      securityQuestion: "What is your pet's name?",
    );
  }

  @override
  Future<PrivateVaultStatus> refresh() async => state;

  @override
  Future<VaultActionResult> verifyPin(String pin) async {
    if (pin == '2580') {
      return const VaultActionResult(ok: true);
    }
    return const VaultActionResult(
      ok: false,
      error: 'Incorrect 4-digit PIN (4 attempts left).',
      remainingAttempts: 4,
    );
  }
}

class _FakeMediaPlayerNotifier extends MediaPlayerNotifier {
  @override
  MediaPlayerState build() => const MediaPlayerState();

  @override
  Future<bool> openItem(
    DownloadItem item,
    List<DownloadItem> allDownloads, {
    bool openExpanded = true,
    int initialDurationMs = 0,
    int? textureId,
    int videoWidth = 0,
    int videoHeight = 0,
  }) async {
    if (!item.isPlayableVideo && !item.isPlayableAudio) return false;
    state = MediaPlayerState(
      currentItem: item,
      queue: MediaPlayerNotifier.filterQueueFor(item, allDownloads),
      displayMode: item.isPlayableVideo
          ? PlayerDisplayMode.fullscreen
          : PlayerDisplayMode.expanded,
      textureId: textureId,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
      isLoading: false,
      isPlaying: true,
      durationMs: 180000,
      positionMs: 15000,
    );
    return true;
  }

  @override
  Future<void> close() async {
    state = const MediaPlayerState();
  }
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
      deviceCode: 'YTF-DEVTEST1',
    );
    state = activated;
    return activated;
  }
}
