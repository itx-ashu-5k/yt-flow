import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../providers/downloads_provider.dart';
import '../providers/private_vault_provider.dart';

const List<String> presetVaultSecurityQuestions = [
  "What is your pet's name?",
  'What is your childhood nickname?',
  'Which city were you born in?',
  "What is your mother's first name?",
  'What is your favorite movie or song?',
  'Custom question...',
];

Future<bool> showVaultSetupPinDialog(BuildContext context, WidgetRef ref) async {
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _VaultSetupDialog(),
  );
  return ok == true;
}

Future<bool> showVaultChangePinDialog(BuildContext context, WidgetRef ref) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => const _VaultChangePinDialog(),
  );
  return ok == true;
}

Future<bool> showVaultUpdateQuestionDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => const _VaultUpdateQuestionDialog(),
  );
  return ok == true;
}

/// Returns `true` when PIN was reset or vault was wiped and reset.
Future<bool> showVaultResetPinDialog(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onBeforeDeviceLock,
  VoidCallback? onAfterDeviceLock,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _VaultResetPinDialog(
      onBeforeDeviceLock: onBeforeDeviceLock,
      onAfterDeviceLock: onAfterDeviceLock,
    ),
  );
  return ok == true;
}

class _PinField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? hint;

  const _PinField({
    required this.controller,
    required this.label,
    this.hint,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      obscureText: true,
      maxLength: 4,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        labelText: label,
        hintText: hint ?? '••••',
        counterText: '',
        prefixIcon: const Icon(Icons.pin_outlined),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String? message;

  const _ErrorBanner(this.message);

  @override
  Widget build(BuildContext context) {
    if (message == null || message!.isEmpty) return const SizedBox.shrink();
    final c = context.ytColors;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.danger.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 17, color: c.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message!,
              style: TextStyle(fontSize: 12, color: c.danger),
            ),
          ),
        ],
      ),
    );
  }
}

class _SecurityQuestionSection extends StatelessWidget {
  final String selectedQuestion;
  final ValueChanged<String> onQuestionChanged;
  final TextEditingController customQuestionCtrl;
  final TextEditingController answerCtrl;

  const _SecurityQuestionSection({
    required this.selectedQuestion,
    required this.onQuestionChanged,
    required this.customQuestionCtrl,
    required this.answerCtrl,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: selectedQuestion,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Security Question (for PIN Recovery)',
            prefixIcon: Icon(Icons.help_outline_rounded),
          ),
          items: presetVaultSecurityQuestions
              .map(
                (q) => DropdownMenuItem<String>(
                  value: q,
                  child: Text(q, overflow: TextOverflow.ellipsis),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) onQuestionChanged(v);
          },
        ),
        if (selectedQuestion == 'Custom question...') ...[
          const SizedBox(height: 10),
          TextField(
            controller: customQuestionCtrl,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Your Custom Question',
              hintText: 'e.g. Name of my first school?',
            ),
          ),
        ],
        const SizedBox(height: 10),
        TextField(
          controller: answerCtrl,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Security Answer',
            hintText: 'Remember this answer to recover PIN safely',
            prefixIcon: Icon(Icons.shield_outlined),
          ),
        ),
      ],
    );
  }
}

class _VaultSetupDialog extends ConsumerStatefulWidget {
  const _VaultSetupDialog();

  @override
  ConsumerState<_VaultSetupDialog> createState() => _VaultSetupDialogState();
}

class _VaultSetupDialogState extends ConsumerState<_VaultSetupDialog> {
  final _pinCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  final _customQuestionCtrl = TextEditingController();
  final _answerCtrl = TextEditingController();
  String _selectedQuestion = presetVaultSecurityQuestions.first;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _pinCtrl.dispose();
    _confirmCtrl.dispose();
    _customQuestionCtrl.dispose();
    _answerCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _pinCtrl.text.trim();
    final confirm = _confirmCtrl.text.trim();
    final question = _selectedQuestion == 'Custom question...'
        ? _customQuestionCtrl.text.trim()
        : _selectedQuestion;
    final answer = _answerCtrl.text.trim();

    if (!PrivateVaultNotifier.isValidFourDigitPin(pin)) {
      setState(() => _error = 'Please enter a 4-digit numeric PIN.');
      return;
    }
    if (pin != confirm) {
      setState(() => _error = 'PIN and Confirm PIN do not match.');
      return;
    }
    if (question.length < 4) {
      setState(() => _error = 'Please enter a valid security question.');
      return;
    }
    if (answer.length < 2) {
      setState(() => _error = 'Security answer must be at least 2 characters.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await ref.read(privateVaultProvider.notifier).setupPin(
            pin: pin,
            question: question,
            answer: answer,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return AlertDialog(
      title: const Text('Setup Private Folder PIN'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Set a 4-digit PIN and a Security Question. Files in your Private Folder stay hidden from Gallery, File Manager & History.',
              style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4),
            ),
            const SizedBox(height: 12),
            _PinField(controller: _pinCtrl, label: 'Create 4-Digit PIN'),
            const SizedBox(height: 10),
            _PinField(controller: _confirmCtrl, label: 'Confirm 4-Digit PIN'),
            const SizedBox(height: 12),
            _SecurityQuestionSection(
              selectedQuestion: _selectedQuestion,
              onQuestionChanged: (v) => setState(() => _selectedQuestion = v),
              customQuestionCtrl: _customQuestionCtrl,
              answerCtrl: _answerCtrl,
            ),
            _ErrorBanner(_error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving...' : 'Save PIN'),
        ),
      ],
    );
  }
}

class _VaultChangePinDialog extends ConsumerStatefulWidget {
  const _VaultChangePinDialog();

  @override
  ConsumerState<_VaultChangePinDialog> createState() =>
      _VaultChangePinDialogState();
}

class _VaultChangePinDialogState extends ConsumerState<_VaultChangePinDialog> {
  final _oldCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _oldCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final oldPin = _oldCtrl.text.trim();
    final newPin = _newCtrl.text.trim();
    final confirm = _confirmCtrl.text.trim();

    if (!PrivateVaultNotifier.isValidFourDigitPin(oldPin) ||
        !PrivateVaultNotifier.isValidFourDigitPin(newPin)) {
      setState(() => _error = 'Both current and new PINs must be 4 digits.');
      return;
    }
    if (newPin != confirm) {
      setState(() => _error = 'New PIN and Confirm PIN do not match.');
      return;
    }
    if (oldPin == newPin) {
      setState(() => _error = 'Please choose a different 4-digit PIN.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final res = await ref.read(privateVaultProvider.notifier).changePin(
            oldPin: oldPin,
            newPin: newPin,
          );
      if (!mounted) return;
      if (res.ok) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _saving = false;
          _error = res.error.isNotEmpty ? res.error : 'Current PIN is incorrect.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change 4-Digit PIN'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PinField(controller: _oldCtrl, label: 'Current 4-Digit PIN'),
            const SizedBox(height: 10),
            _PinField(controller: _newCtrl, label: 'New 4-Digit PIN'),
            const SizedBox(height: 10),
            _PinField(controller: _confirmCtrl, label: 'Confirm New PIN'),
            _ErrorBanner(_error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Updating...' : 'Change PIN'),
        ),
      ],
    );
  }
}

class _VaultUpdateQuestionDialog extends ConsumerStatefulWidget {
  const _VaultUpdateQuestionDialog();

  @override
  ConsumerState<_VaultUpdateQuestionDialog> createState() =>
      _VaultUpdateQuestionDialogState();
}

class _VaultUpdateQuestionDialogState
    extends ConsumerState<_VaultUpdateQuestionDialog> {
  final _pinCtrl = TextEditingController();
  final _customQuestionCtrl = TextEditingController();
  final _answerCtrl = TextEditingController();
  String _selectedQuestion = presetVaultSecurityQuestions.first;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _pinCtrl.dispose();
    _customQuestionCtrl.dispose();
    _answerCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _pinCtrl.text.trim();
    final question = _selectedQuestion == 'Custom question...'
        ? _customQuestionCtrl.text.trim()
        : _selectedQuestion;
    final answer = _answerCtrl.text.trim();

    if (!PrivateVaultNotifier.isValidFourDigitPin(pin)) {
      setState(() => _error = 'Enter your current 4-digit PIN.');
      return;
    }
    if (question.length < 4 || answer.length < 2) {
      setState(() => _error = 'Enter a valid security question and answer.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final res = await ref
          .read(privateVaultProvider.notifier)
          .updateSecurityQuestion(
            currentPin: pin,
            question: question,
            answer: answer,
          );
      if (!mounted) return;
      if (res.ok) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _saving = false;
          _error = res.error.isNotEmpty ? res.error : 'Incorrect current PIN.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Update Security Question'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PinField(controller: _pinCtrl, label: 'Current 4-Digit PIN'),
            const SizedBox(height: 12),
            _SecurityQuestionSection(
              selectedQuestion: _selectedQuestion,
              onQuestionChanged: (v) => setState(() => _selectedQuestion = v),
              customQuestionCtrl: _customQuestionCtrl,
              answerCtrl: _answerCtrl,
            ),
            _ErrorBanner(_error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving...' : 'Save Question'),
        ),
      ],
    );
  }
}

enum _ResetMode { menu, deviceNewPin, securityQuestion, wipeConfirm }

class _VaultResetPinDialog extends ConsumerStatefulWidget {
  final VoidCallback? onBeforeDeviceLock;
  final VoidCallback? onAfterDeviceLock;

  const _VaultResetPinDialog({
    this.onBeforeDeviceLock,
    this.onAfterDeviceLock,
  });

  @override
  ConsumerState<_VaultResetPinDialog> createState() =>
      _VaultResetPinDialogState();
}

class _VaultResetPinDialogState extends ConsumerState<_VaultResetPinDialog> {
  _ResetMode _mode = _ResetMode.menu;
  final _answerCtrl = TextEditingController();
  final _newPinCtrl = TextEditingController();
  final _confirmPinCtrl = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _answerCtrl.dispose();
    _newPinCtrl.dispose();
    _confirmPinCtrl.dispose();
    super.dispose();
  }

  Future<void> _startDeviceLockReset() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    widget.onBeforeDeviceLock?.call();
    bool verified = false;
    try {
      verified = await ref.read(privateVaultProvider.notifier).verifyDeviceLock();
    } finally {
      widget.onAfterDeviceLock?.call();
    }
    if (!mounted) return;
    if (verified) {
      setState(() {
        _busy = false;
        _error = null;
        _newPinCtrl.clear();
        _confirmPinCtrl.clear();
        _mode = _ResetMode.deviceNewPin;
      });
    } else {
      setState(() {
        _busy = false;
        _error = 'Phone screen lock verification was cancelled or failed.';
      });
    }
  }

  Future<void> _submitDeviceNewPin() async {
    final newPin = _newPinCtrl.text.trim();
    final confirm = _confirmPinCtrl.text.trim();
    if (!PrivateVaultNotifier.isValidFourDigitPin(newPin)) {
      setState(() => _error = 'Enter a valid 4-digit PIN.');
      return;
    }
    if (newPin != confirm) {
      setState(() => _error = 'PINs do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res =
          await ref.read(privateVaultProvider.notifier).resetWithDeviceLock(newPin);
      if (!mounted) return;
      if (res.ok) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _busy = false;
          _error = res.error.isNotEmpty ? res.error : 'Could not reset PIN.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _submitSecurityQuestionReset() async {
    final ans = _answerCtrl.text.trim();
    final newPin = _newPinCtrl.text.trim();
    final confirm = _confirmPinCtrl.text.trim();
    if (ans.length < 2) {
      setState(() => _error = 'Enter your security answer.');
      return;
    }
    if (!PrivateVaultNotifier.isValidFourDigitPin(newPin)) {
      setState(() => _error = 'Enter a valid 4-digit PIN.');
      return;
    }
    if (newPin != confirm) {
      setState(() => _error = 'PINs do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(privateVaultProvider.notifier)
          .resetWithSecurityAnswer(answer: ans, newPin: newPin);
      if (!mounted) return;
      if (res.ok) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _busy = false;
          _error = res.error.isNotEmpty
              ? res.error
              : 'Incorrect security answer.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _submitWipeAndReset() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(privateVaultProvider.notifier).wipeAndReset(keepPin: false);
      await ref.read(downloadsProvider.notifier).removePrivateCompletedFromState();
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final status = ref.watch(privateVaultProvider);

    return AlertDialog(
      title: Text(
        switch (_mode) {
          _ResetMode.menu => 'Forgot or Reset PIN',
          _ResetMode.deviceNewPin => 'Set New 4-Digit PIN',
          _ResetMode.securityQuestion => 'Recover with Security Question',
          _ResetMode.wipeConfirm => 'Wipe Private Folder & Reset PIN?',
        },
      ),
      content: SingleChildScrollView(
        child: switch (_mode) {
          _ResetMode.menu => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Choose how to reset your 4-digit Private Folder PIN:',
                  style: TextStyle(fontSize: 12.5, color: c.muted),
                ),
                const SizedBox(height: 12),
                _RecoveryOptionTile(
                  icon: Icons.fingerprint_rounded,
                  title: 'Use Phone Screen Lock',
                  subtitle: status.canUseDeviceLock
                      ? 'Verify Fingerprint, Face, or Phone PIN • Videos stay safe'
                      : 'No phone screen lock enabled in Android Settings',
                  enabled: status.canUseDeviceLock && !_busy,
                  onTap: _startDeviceLockReset,
                ),
                const SizedBox(height: 8),
                _RecoveryOptionTile(
                  icon: Icons.help_outline_rounded,
                  title: 'Answer Security Question',
                  subtitle: status.hasSecurityQuestion
                      ? 'Recover PIN without losing private files'
                      : 'No security question set',
                  enabled: status.hasSecurityQuestion && !_busy,
                  onTap: () => setState(() {
                    _error = null;
                    _answerCtrl.clear();
                    _newPinCtrl.clear();
                    _confirmPinCtrl.clear();
                    _mode = _ResetMode.securityQuestion;
                  }),
                ),
                const SizedBox(height: 8),
                _RecoveryOptionTile(
                  icon: Icons.delete_forever_rounded,
                  title: 'Wipe Private Folder & Reset PIN',
                  subtitle: 'Last resort: permanently deletes all private media files',
                  destructive: true,
                  enabled: !_busy,
                  onTap: () => setState(() {
                    _error = null;
                    _mode = _ResetMode.wipeConfirm;
                  }),
                ),
                _ErrorBanner(_error),
              ],
            ),
          _ResetMode.deviceNewPin => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Phone lock verified. Enter a new 4-digit PIN (your private files stay safe):',
                  style: TextStyle(fontSize: 12.5, color: c.muted),
                ),
                const SizedBox(height: 12),
                _PinField(controller: _newPinCtrl, label: 'New 4-Digit PIN'),
                const SizedBox(height: 10),
                _PinField(controller: _confirmPinCtrl, label: 'Confirm New PIN'),
                _ErrorBanner(_error),
              ],
            ),
          _ResetMode.securityQuestion => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.softSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.cardBorder),
                  ),
                  child: Text(
                    status.securityQuestion,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _answerCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Your Answer',
                    prefixIcon: Icon(Icons.shield_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                _PinField(controller: _newPinCtrl, label: 'New 4-Digit PIN'),
                const SizedBox(height: 10),
                _PinField(controller: _confirmPinCtrl, label: 'Confirm New PIN'),
                _ErrorBanner(_error),
              ],
            ),
          _ResetMode.wipeConfirm => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'This will permanently DELETE all videos, audio, and photos inside your Private Folder and clear your old PIN so you can set a new one. This cannot be undone.',
                  style: TextStyle(fontSize: 13, color: c.danger, height: 1.45),
                ),
                _ErrorBanner(_error),
              ],
            ),
        },
      ),
      actions: switch (_mode) {
        _ResetMode.menu => [
            TextButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(false),
              child: const Text('Close'),
            ),
          ],
        _ResetMode.deviceNewPin => [
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _error = null;
                        _mode = _ResetMode.menu;
                      }),
              child: const Text('Back'),
            ),
            FilledButton(
              onPressed: _busy ? null : _submitDeviceNewPin,
              child: Text(_busy ? 'Saving...' : 'Save New PIN'),
            ),
          ],
        _ResetMode.securityQuestion => [
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _error = null;
                        _mode = _ResetMode.menu;
                      }),
              child: const Text('Back'),
            ),
            FilledButton(
              onPressed: _busy ? null : _submitSecurityQuestionReset,
              child: Text(_busy ? 'Verifying...' : 'Reset PIN'),
            ),
          ],
        _ResetMode.wipeConfirm => [
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _error = null;
                        _mode = _ResetMode.menu;
                      }),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: c.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: _busy ? null : _submitWipeAndReset,
              child: Text(_busy ? 'Wiping...' : 'Wipe & Reset PIN'),
            ),
          ],
      },
    );
  }
}

class _RecoveryOptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;
  final bool destructive;
  final VoidCallback onTap;

  const _RecoveryOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onTap,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final fg = destructive ? c.danger : (enabled ? c.ink : c.muted);
    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: Material(
        color: c.softSurface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: enabled ? onTap : null,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: destructive ? c.danger.withValues(alpha: 0.4) : c.cardBorder,
              ),
            ),
            child: Row(
              children: [
                Icon(icon, color: fg, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(fontSize: 11.5, color: c.muted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: c.muted, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
