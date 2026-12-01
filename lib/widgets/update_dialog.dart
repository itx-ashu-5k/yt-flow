import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/constants/app_constants.dart';
import '../core/theme/app_theme.dart';
import '../models/app_update_info.dart';
import '../providers/settings_provider.dart';
import '../services/native_bridge.dart';

/// Checks the public release manifest and prompts the user with Install / Ignore options.
Future<bool> checkAndPromptForUpdate(
  BuildContext context,
  WidgetRef ref, {
  bool manual = false,
}) async {
  try {
    final map = await NativeBridge.instance.checkForUpdate(
      AppConstants.updateManifestUrl,
    );
    if (map.isEmpty || !context.mounted) return false;
    final info = AppUpdateInfo.fromMap(map);
    final ignoredCode = ref.read(settingsProvider).ignoredUpdateVersionCode;
    if (!info.shouldPrompt(ignoredVersionCode: ignoredCode, manual: manual)) {
      return false;
    }
    if (!context.mounted) return false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UpdateAvailableDialog(info: info),
    );
    return true;
  } catch (_) {
    if (manual) rethrow;
    return false;
  }
}

/// Modal dialog displayed when a newer YT Flow release is available.
class UpdateAvailableDialog extends ConsumerStatefulWidget {
  final AppUpdateInfo info;

  const UpdateAvailableDialog({super.key, required this.info});

  @override
  ConsumerState<UpdateAvailableDialog> createState() =>
      _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends ConsumerState<UpdateAvailableDialog> {
  StreamSubscription<int>? _progressSub;
  bool _downloading = false;
  bool _needsPermission = false;
  int _progress = 0;
  String? _errorText;

  @override
  void dispose() {
    _progressSub?.cancel();
    super.dispose();
  }

  Future<void> _onIgnore() async {
    if (_downloading) return;
    await ref
        .read(settingsProvider.notifier)
        .setIgnoredUpdateVersionCode(widget.info.versionCode);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _onInstall() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _needsPermission = false;
      _progress = 0;
      _errorText = null;
    });

    await _progressSub?.cancel();
    _progressSub = NativeBridge.instance.updateProgressEvents().listen((pct) {
      if (mounted) {
        setState(() => _progress = pct.clamp(0, 100));
      }
    });

    try {
      final outcome = await NativeBridge.instance.downloadAndInstallUpdate(
        widget.info.apkUrl,
      );
      if (!mounted) return;
      if (outcome == 'needs_permission') {
        setState(() {
          _downloading = false;
          _needsPermission = true;
          _progress = 100;
        });
      } else {
        setState(() => _downloading = false);
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _errorText = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      await _progressSub?.cancel();
      _progressSub = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final currentVer = widget.info.currentVersion.isNotEmpty
        ? widget.info.currentVersion
        : AppConstants.appVersion;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: c.heroBackground,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              Icons.system_update_rounded,
              size: 20,
              color: c.heroForeground,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'New Update Available',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.softSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.cardBorder),
              ),
              child: Row(
                children: [
                  Text(
                    'v$currentVer',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: c.muted,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 15,
                      color: c.muted,
                    ),
                  ),
                  Text(
                    'v${widget.info.latestVersion}',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                ],
              ),
            ),
            if (widget.info.changelog.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'What\'s New',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: c.muted,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.info.changelog,
                style: TextStyle(fontSize: 13.5, height: 1.45, color: c.ink),
              ),
            ],
            if (_downloading) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: _progress > 0 ? _progress / 100.0 : null,
                  minHeight: 6,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _progress > 0
                    ? 'Downloading update... $_progress%'
                    : 'Connecting to release server...',
                style: TextStyle(fontSize: 12.5, color: c.muted),
              ),
            ],
            if (_needsPermission) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.softSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.warning),
                ),
                child: Text(
                  'Allow "Install unknown apps" for YT Flow in Settings, then tap Install Now.',
                  style: TextStyle(fontSize: 12.5, color: c.ink, height: 1.35),
                ),
              ),
            ],
            if (_errorText != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorText!,
                style: TextStyle(fontSize: 12.5, color: c.danger),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _downloading ? null : _onIgnore,
          child: const Text('Ignore'),
        ),
        FilledButton(
          onPressed: _downloading ? null : _onInstall,
          child: Text(_needsPermission ? 'Install Now' : 'Install'),
        ),
      ],
    );
  }
}
