import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../providers/pro_provider.dart';
import '../utils/pro_clipboard_helper.dart';

/// Shows a 1-tap activation dialog when a YT Flow Pro key is detected in the clipboard.
/// Returns `true` if the user activated a Pro license, `false` if ignored/dismissed.
Future<bool> showProKeyClipboardDialog(
  BuildContext context,
  WidgetRef ref,
  String token,
) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => ProKeyClipboardDialog(token: token),
  );
  return result == true;
}

class ProKeyClipboardDialog extends ConsumerStatefulWidget {
  final String token;

  const ProKeyClipboardDialog({super.key, required this.token});

  @override
  ConsumerState<ProKeyClipboardDialog> createState() =>
      _ProKeyClipboardDialogState();
}

class _ProKeyClipboardDialogState extends ConsumerState<ProKeyClipboardDialog> {
  bool _activating = false;
  String? _errorText;

  Future<void> _activate() async {
    setState(() {
      _activating = true;
      _errorText = null;
    });

    try {
      final status = await ref.read(proProvider.notifier).activateKey(widget.token);
      if (!mounted) return;
      if (status.isPro) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'YT Flow ${status.planLabel} activated! 4K, Dubbed Audio & Playlists unlocked.',
            ),
          ),
        );
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _activating = false;
          _errorText = 'License key could not be verified or is expired.';
        });
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _activating = false;
        _errorText = (e.message != null && e.message!.trim().isNotEmpty)
            ? e.message!.trim()
            : 'Invalid, expired, or device-mismatched Pro license key.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _activating = false;
        _errorText = e.toString().isNotEmpty
            ? e.toString()
            : 'Invalid or expired Pro license key.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final preview = ProClipboardHelper.peekMetadata(widget.token);

    return AlertDialog(
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: c.softSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.cardBorder),
            ),
            child: Icon(
              Icons.workspace_premium_outlined,
              size: 19,
              color: c.ink,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Pro Key Detected',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'A YT Flow Pro key was found in your clipboard. Activate it with one tap without pasting manually.',
            style: TextStyle(fontSize: 13.5, height: 1.4, color: c.muted),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.softSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: c.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (preview != null) ...[
                  Text(
                    preview.planLabel,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  if (preview.keyId.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Key ID: ${preview.keyId}',
                      style: TextStyle(fontSize: 12, color: c.muted),
                    ),
                  ],
                  if (preview.deviceCode.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Device Lock: ${preview.deviceCode} (1 Device)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                ],
                Text(
                  preview?.maskedToken ?? widget.token,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: c.muted,
                  ),
                ),
              ],
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 10),
            Text(
              _errorText!,
              style: TextStyle(
                fontSize: 12.5,
                color: c.danger,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _activating ? null : () => Navigator.of(context).pop(false),
          child: const Text('Ignore'),
        ),
        FilledButton.icon(
          onPressed: _activating ? null : _activate,
          icon: _activating
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.bolt_rounded, size: 18),
          label: Text(_activating ? 'Activating...' : '1-Tap Activate'),
        ),
      ],
    );
  }
}
