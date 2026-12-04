import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../providers/private_vault_provider.dart';
import 'vault_pin_dialogs.dart';

/// Compact switch card shown before downloading any link to route it into Private Folder.
class PrivateDownloadToggle extends ConsumerWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final EdgeInsetsGeometry margin;

  const PrivateDownloadToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.margin = EdgeInsets.zero,
  });

  Future<void> _handleToggle(
    BuildContext context,
    WidgetRef ref,
    bool nextValue,
  ) async {
    if (!nextValue) {
      onChanged(false);
      return;
    }
    var status = ref.read(privateVaultProvider);
    if (!status.hasPin) {
      status = await ref.read(privateVaultProvider.notifier).refresh();
    }
    if (!status.hasPin && context.mounted) {
      final created = await showVaultSetupPinDialog(context, ref);
      if (!created) {
        onChanged(false);
        return;
      }
    }
    onChanged(true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.ytColors;
    final status = ref.watch(privateVaultProvider);
    final active = value && status.hasPin;

    return Padding(
      padding: margin,
      child: Material(
        color: active ? c.ink.withValues(alpha: 0.08) : c.softSurface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _handleToggle(context, ref, !active),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active ? c.ink : c.cardBorder,
                width: active ? 1.4 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  active ? Icons.lock_rounded : Icons.lock_outline_rounded,
                  size: 19,
                  color: active ? c.ink : c.muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Save to Private Folder',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        active
                            ? 'Saves straight to your PIN-locked Private Folder'
                            : (status.hasPin
                                ? 'Hidden from Gallery, File Manager & History'
                                : 'Tap to set a 4-digit PIN first'),
                        style: TextStyle(fontSize: 11.5, color: c.muted),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: active,
                  onChanged: (next) => _handleToggle(context, ref, next),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
