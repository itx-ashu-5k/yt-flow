import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/constants/app_constants.dart';
import 'core/theme/app_theme.dart';
import 'providers/settings_provider.dart';
import 'screens/shell/main_shell.dart';
import 'services/database_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    _logStartupIssue('FlutterError: ${details.exceptionAsString()}');
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    _logStartupIssue('PlatformError: $error\n$stack');
    return true;
  };

  late SharedPreferences prefs;
  try {
    prefs = await SharedPreferences.getInstance()
        .timeout(const Duration(seconds: 4));
  } catch (e) {
    _logStartupIssue('SharedPreferences init fallback: $e');
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  }

  try {
    await DatabaseService.instance.init().timeout(const Duration(seconds: 4));
  } catch (e) {
    _logStartupIssue('DatabaseService init warning: $e');
  }

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: const YtFlowApp(),
    ),
  );
}

void _logStartupIssue(String msg) {
  if (kIsWeb || !Platform.isWindows) return;
  try {
    final base = Platform.environment['LOCALAPPDATA'] ??
        Platform.environment['TEMP'] ??
        Directory.current.path;
    final dir = Directory('$base\\yt_flow');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File('${dir.path}\\startup.log');
    file.writeAsStringSync(
      '[${DateTime.now().toIso8601String()}] $msg\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {}
}

/// Root application widget configuring YT Flow Light/Dark themes and MainShell entry.
class YtFlowApp extends ConsumerWidget {
  final Widget? homeOverride;

  const YtFlowApp({super.key, this.homeOverride});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final fontFamily = settings.fontOption.resolveFontFamily();

    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      themeMode: settings.themeMode,
      theme: AppTheme.light(style: settings.themeStyle, fontFamily: fontFamily),
      darkTheme: AppTheme.dark(style: settings.themeStyle, fontFamily: fontFamily),
      home: homeOverride ?? const MainShell(),
    );
  }
}
