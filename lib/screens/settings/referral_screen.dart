import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/settings_provider.dart';
import '../../services/native_bridge.dart';

/// Viral Referral Deal screen: "Refer 5 Friends to Pro, Get Lifetime Pro FREE".
class ReferralScreen extends ConsumerStatefulWidget {
  const ReferralScreen({super.key});

  @override
  ConsumerState<ReferralScreen> createState() => _ReferralScreenState();
}

class _ReferralScreenState extends ConsumerState<ReferralScreen> {
  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label copied: $text')),
    );
  }

  Future<void> _shareReferral(String code) async {
    final message = AppConstants.buildReferralShareMessage(code);
    final ok = await NativeBridge.instance.shareText(
      message,
      subject: 'YT Flow — Ad-Free YouTube Downloader APK',
    );
    if (!ok && mounted) {
      await Clipboard.setData(ClipboardData(text: message));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Invite message copied! Paste it in WhatsApp or Telegram.'),
        ),
      );
    }
  }

  Future<void> _claimOnTelegram(String code) async {
    final url = AppConstants.buildClaimRewardTelegramUrl(code);
    final ok = await NativeBridge.instance.openExternalUrl(url);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Message ${AppConstants.supportTelegramHandle} on Telegram.'),
        ),
      );
    }
  }

  Future<void> _openEmailSupport(String code) async {
    final ok = await NativeBridge.instance.openEmailSupport(
      email: AppConstants.supportEmail,
      subject: 'YT Flow 5-Referral Free Lifetime Claim ($code)',
    );
    if (!ok && mounted) {
      await Clipboard.setData(const ClipboardData(text: AppConstants.supportEmail));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Email copied: ${AppConstants.supportEmail}')),
      );
    }
  }

  Future<void> _editCustomCode(String currentCode) async {
    final updated = await showDialog<String>(
      context: context,
      builder: (_) => _EditReferralCodeDialog(initialCode: currentCode),
    );

    if (updated != null && mounted) {
      final ok = await ref.read(settingsProvider.notifier).setReferralCode(updated);
      if (ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Referral code updated to $updated')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final code = ref.watch(settingsProvider).referralCode;
    final shareLink = AppConstants.buildReferralLink(code);

    return Scaffold(
      appBar: AppBar(title: const Text('Refer 5 Friends • Free Lifetime')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: c.heroBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.heroBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: c.heroForeground.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'STUDENT & GROUP DEAL',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: c.heroForeground,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Refer 5 Friends to Pro, Get Lifetime Key FREE',
                  style: TextStyle(
                    fontSize: 20,
                    height: 1.22,
                    fontWeight: FontWeight.w800,
                    color: c.heroForeground,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Apne 5 doston ko Pro dilwao aur apna ₹${AppConstants.proLifetimePriceInr} Lifetime Pro Key bilkul free paao — zero ads, 4K downloads, Hindi/English dubbed tracks & Playlists forever!',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: c.heroForeground.withValues(alpha: 0.82),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Your Referral Code',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => _editCustomCode(code),
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Customize'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    decoration: BoxDecoration(
                      color: c.softSurface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.cardBorder),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            code,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.1,
                              color: c.ink,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy Referral Code',
                          onPressed: () => _copyText(code, 'Referral code'),
                          icon: const Icon(Icons.copy_rounded, size: 20),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Official Invite Link',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: c.muted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _copyText(shareLink, 'Invite link'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: c.softSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.cardBorder),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              shareLink,
                              style: TextStyle(fontSize: 12, color: c.ink),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(Icons.link_rounded, size: 18, color: c.muted),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () => _shareReferral(code),
                    icon: const Icon(Icons.share_rounded, size: 19),
                    label: const Text('Share Invite to College / Friends'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => _copyText(shareLink, 'Invite link'),
                    icon: const Icon(Icons.content_copy_rounded, size: 17),
                    label: const Text('Copy Invite Link'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'How the 5-Referral Deal Works',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const _StepTile(
                    step: '1',
                    title: 'Share Link & Code',
                    subtitle:
                        'Send your invite link to friends, hostel groups, or Telegram channels.',
                  ),
                  const SizedBox(height: 10),
                  _StepTile(
                    step: '2',
                    title: 'Friends Upgrade Using $code',
                    subtitle:
                        'When a friend buys Monthly (₹${AppConstants.proMonthlyPriceInr}), Yearly (₹${AppConstants.proYearlyPriceInr}), or Lifetime Pro, they enter $code or use your invite link.',
                  ),
                  const SizedBox(height: 10),
                  const _StepTile(
                    step: '3',
                    title: 'Claim Lifetime Key FREE at 5/5',
                    subtitle:
                        'After 5 paid Pro referrals are verified, tap Claim below and paste your 1-tap Lifetime Key!',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Completed 5 Referrals?',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Send your code ($code) on Telegram to verify your 5/5 count and receive your Free Lifetime Pro key.',
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: c.muted),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => _claimOnTelegram(code),
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: const Text(
                      'Claim Lifetime Key (${AppConstants.supportTelegramHandle})',
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: () => _openEmailSupport(code),
                    icon: const Icon(Icons.mail_outline_rounded, size: 17),
                    label: const Text('Or Email ${AppConstants.supportEmail}'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  final String step;
  final String title;
  final String subtitle;

  const _StepTile({
    required this.step,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.heroBackground,
            shape: BoxShape.circle,
          ),
          child: Text(
            step,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: c.heroForeground,
            ),
          ),
        ),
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
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(fontSize: 12.5, height: 1.4, color: c.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EditReferralCodeDialog extends StatefulWidget {
  final String initialCode;

  const _EditReferralCodeDialog({required this.initialCode});

  @override
  State<_EditReferralCodeDialog> createState() => _EditReferralCodeDialogState();
}

class _EditReferralCodeDialogState extends State<_EditReferralCodeDialog> {
  late final TextEditingController _controller;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initialCode.replaceFirst('YTF-', ''),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Customize Referral Code'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Choose an easy name or tag for college & friend groups (e.g. RAHUL24 -> YTF-RAHUL24).',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                prefixText: 'YTF-',
                labelText: 'Custom Tag',
                hintText: 'RAHUL24',
                errorText: _errorMsg,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final norm = AppConstants.normalizeReferralCode(_controller.text);
            if (norm.isEmpty) {
              setState(() {
                _errorMsg = 'Use at least 2 letters or numbers.';
              });
              return;
            }
            Navigator.of(context).pop(norm);
          },
          child: const Text('Save Code'),
        ),
      ],
    );
  }
}
