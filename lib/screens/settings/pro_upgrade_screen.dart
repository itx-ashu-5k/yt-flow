import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/pro_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/upi_qr_card.dart';
import 'referral_screen.dart';

enum _ProPlanTier {
  monthly('Monthly', AppConstants.proMonthlyPriceInr, '/ month', '30 days validity'),
  yearly('Yearly', AppConstants.proYearlyPriceInr, '/ year', '365 days • Save 43%'),
  lifetime('Lifetime', AppConstants.proLifetimePriceInr, 'one-time', 'Never expires');

  final String title;
  final int priceInr;
  final String periodLabel;
  final String subtitle;

  const _ProPlanTier(
    this.title,
    this.priceInr,
    this.periodLabel,
    this.subtitle,
  );
}

/// YT Flow Pro screen for Monthly, Yearly & Lifetime plans, UPI payment/QR, and key activation.
class ProUpgradeScreen extends ConsumerStatefulWidget {
  const ProUpgradeScreen({super.key});

  @override
  ConsumerState<ProUpgradeScreen> createState() => _ProUpgradeScreenState();
}

class _ProUpgradeScreenState extends ConsumerState<ProUpgradeScreen> {
  _ProPlanTier _selectedTier = _ProPlanTier.yearly;
  bool _showQr = true;
  bool _activating = false;
  String? _statusMessage;
  bool _statusIsError = false;
  final TextEditingController _keyController = TextEditingController();
  late final TextEditingController _referralController;

  @override
  void initState() {
    super.initState();
    final savedRef = ref.read(settingsProvider).referredByCode;
    _referralController = TextEditingController(text: savedRef);
  }

  @override
  void dispose() {
    _keyController.dispose();
    _referralController.dispose();
    super.dispose();
  }

  String get _effectiveReferralCode =>
      AppConstants.normalizeReferralCode(_referralController.text);

  String _upiPaymentNote(String deviceCode) {
    final devNorm = AppConstants.normalizeReferralCode(deviceCode);
    final refCode = _effectiveReferralCode;
    final parts = <String>['YT Flow ${_selectedTier.title}'];
    if (devNorm.isNotEmpty) parts.add('[$devNorm]');
    if (refCode.isNotEmpty) parts.add('[Ref:$refCode]');
    return parts.join(' ');
  }

  Future<void> _payViaUpi(String deviceCode) async {
    final refCode = _effectiveReferralCode;
    await ref.read(settingsProvider.notifier).setReferredByCode(refCode);
    final ok = await NativeBridge.instance.openUpiPayment(
      upiId: AppConstants.upiId,
      payeeName: AppConstants.upiPayeeName,
      amount: _selectedTier.priceInr.toString(),
      note: _upiPaymentNote(deviceCode),
    );
    if (!ok && mounted) {
      setState(() {
        _showQr = true;
        _statusIsError = false;
        _statusMessage =
            'No UPI app found directly — scan the QR or pay to ${AppConstants.upiId}.';
      });
    }
  }

  Future<void> _copyDeviceId(String deviceCode) async {
    await Clipboard.setData(ClipboardData(text: deviceCode));
    if (mounted) {
      setState(() {
        _statusIsError = false;
        _statusMessage = 'Copied Device ID: $deviceCode';
      });
    }
  }

  Future<void> _copyUpiId() async {
    await Clipboard.setData(const ClipboardData(text: AppConstants.upiId));
    if (mounted) {
      setState(() {
        _statusIsError = false;
        _statusMessage = 'Copied UPI ID: ${AppConstants.upiId}';
      });
    }
  }

  Future<void> _openTelegram(String deviceCode) async {
    final refCode = _effectiveReferralCode;
    await ref.read(settingsProvider.notifier).setReferredByCode(refCode);
    final url = AppConstants.buildProPaymentTelegramUrl(
      planTitle: _selectedTier.title,
      priceInr: _selectedTier.priceInr,
      deviceCode: deviceCode,
      referralCode: refCode,
    );
    var ok = await NativeBridge.instance.openExternalUrl(url);
    if (!ok) {
      ok = await NativeBridge.instance.openExternalUrl(
        AppConstants.supportTelegramUrl,
      );
    }
    if (!ok && mounted) {
      setState(() {
        _statusIsError = true;
        _statusMessage =
            'Could not open Telegram. Message ${AppConstants.supportTelegramHandle}';
      });
    }
  }

  Future<void> _openSupportEmail() async {
    await NativeBridge.instance.openEmailSupport(
      email: AppConstants.supportEmail,
      subject: 'YT Flow Pro Support',
    );
  }

  Future<void> _pasteKey() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isNotEmpty) {
        _keyController.text = text;
      }
    } catch (_) {
      // Ignore clipboard restriction
    }
  }

  Future<void> _activateKey() async {
    final key = _keyController.text.trim();
    if (key.isEmpty) {
      setState(() {
        _statusIsError = true;
        _statusMessage = 'Please paste your Pro license key (YTF1...).';
      });
      return;
    }

    setState(() {
      _activating = true;
      _statusMessage = null;
    });

    try {
      final result = await ref.read(proProvider.notifier).activateKey(key);
      if (!mounted) return;
      _keyController.clear();
      setState(() {
        _statusIsError = false;
        _statusMessage =
            '${result.planLabel} activated! 2K/4K, Dubbed Languages & Playlists are now unlocked.';
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMessage = e.message ?? 'Invalid Pro license key.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMessage = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() => _activating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final pro = ref.watch(proProvider);
    final myDeviceCode = ref.watch(settingsProvider).referralCode;
    final upiUri = AppConstants.buildUpiUri(
      amount: _selectedTier.priceInr.toString(),
      note: _upiPaymentNote(myDeviceCode),
    );

    final baseValidity = pro.isLifetime
        ? 'Lifetime Access (Never Expires)'
        : pro.expiresAtMs > 0
            ? 'Valid until ${DateFormat('dd MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(pro.expiresAtMs))}'
            : 'Active';
    final expiryLabel = pro.deviceCode.isNotEmpty
        ? '$baseValidity • Locked to ${pro.deviceCode}'
        : baseValidity;

    return Scaffold(
      appBar: AppBar(title: const Text('YT Flow Pro')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 780;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  wide ? 28 : 16,
                  wide ? 20 : 12,
                  wide ? 28 : 16,
                  28,
                ),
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
                Row(
                  children: [
                    Icon(
                      pro.isPro
                          ? Icons.verified_rounded
                          : Icons.workspace_premium_rounded,
                      color: c.heroForeground,
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        pro.isPro ? '${pro.planLabel} Active' : 'Unlock YT Flow Pro',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: c.heroForeground,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  pro.isPro
                      ? expiryLabel
                      : (pro.isExpired
                          ? 'Your previous Pro pass expired. Renew any plan below.'
                          : '1440p & 4K Ultra-HD Videos • Multi-Audio Dubbed Languages • Batch Playlist Downloads'),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: c.heroForeground.withValues(alpha: 0.82),
                  ),
                ),
                if (pro.isPro) ...[
                  const SizedBox(height: 12),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.heroForeground,
                      side: BorderSide(
                        color: c.heroForeground.withValues(alpha: 0.45),
                      ),
                    ),
                    onPressed: () => ref.read(proProvider.notifier).clearKey(),
                    child: const Text('Remove / Switch License Key'),
                  ),
                ],
              ],
            ),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.softSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _statusIsError ? c.danger : c.success),
              ),
              child: Text(
                _statusMessage!,
                style: TextStyle(
                  fontSize: 13,
                  color: _statusIsError ? c.danger : c.ink,
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'What\'s Included in Pro',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const _BenefitRow(
                    icon: Icons.four_k_rounded,
                    text: '1440p (2K) & 2160p (4K) Ultra-HD Video Downloads',
                  ),
                  const SizedBox(height: 8),
                  const _BenefitRow(
                    icon: Icons.translate_rounded,
                    text: 'Multi-Audio Dubbed Languages (Hindi, English, etc.)',
                  ),
                  const SizedBox(height: 8),
                  const _BenefitRow(
                    icon: Icons.playlist_add_check_rounded,
                    text: 'Unlimited Selective Batch Playlist Downloads',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Free users still enjoy up to 1080p MP4/WebM and MP3 (up to 320 kbps) / M4A / OPUS.',
                    style: TextStyle(fontSize: 12, color: c.muted),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: Icon(Icons.card_giftcard_rounded, color: c.ink),
              title: const Text(
                'Get Lifetime Pro FREE (5 Referrals)',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Apne 5 doston ko Pro dilwao aur Lifetime Key bilkul free paao',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ReferralScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '1. Choose a Pro Plan',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 8),
          for (final tier in _ProPlanTier.values) ...[
            GestureDetector(
              onTap: () => setState(() => _selectedTier = tier),
              child: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                decoration: BoxDecoration(
                  color: _selectedTier == tier ? c.heroBackground : null,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _selectedTier == tier ? c.ink : c.cardBorder,
                    width: _selectedTier == tier ? 1.6 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _selectedTier == tier
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 20,
                      color: _selectedTier == tier ? c.heroForeground : c.muted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${tier.title} Pro',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: _selectedTier == tier
                                  ? c.heroForeground
                                  : c.ink,
                            ),
                          ),
                          Text(
                            tier.subtitle,
                            style: TextStyle(
                              fontSize: 12,
                              color: _selectedTier == tier
                                  ? c.heroForeground.withValues(alpha: 0.78)
                                  : c.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '₹${tier.priceInr}',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: _selectedTier == tier
                                ? c.heroForeground
                                : c.ink,
                          ),
                        ),
                        Text(
                          tier.periodLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: _selectedTier == tier
                                ? c.heroForeground.withValues(alpha: 0.78)
                                : c.muted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            '2. Pay via UPI & Receive Key',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: c.softSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.cardBorder),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.phonelink_lock_rounded, size: 18, color: c.ink),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Your Device ID (1-Device Lock)',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.muted,
                                ),
                              ),
                              Text(
                                myDeviceCode,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: c.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy Device ID',
                          onPressed: () => _copyDeviceId(myDeviceCode),
                          icon: const Icon(Icons.copy_rounded, size: 18),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '1 key works on 1 device only. Same Device ID stays active if you reinstall on this phone.',
                    style: TextStyle(fontSize: 11.5, color: c.muted),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _referralController,
                    textCapitalization: TextCapitalization.characters,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: "Friend's Referral Code (Optional)",
                      hintText: 'YTF-XXXXXX',
                      helperText:
                          'Credits your friend (5 Pro referrals = Free Lifetime Key)',
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () => _payViaUpi(myDeviceCode),
                    icon: const Icon(Icons.account_balance_wallet_outlined, size: 19),
                    label: Text(
                      'Pay ₹${_selectedTier.priceInr} (${_selectedTier.title}) via UPI',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _copyUpiId,
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('Copy UPI ID'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => setState(() => _showQr = !_showQr),
                          icon: const Icon(Icons.qr_code_rounded, size: 17),
                          label: Text(_showQr ? 'Hide QR' : 'Show QR'),
                        ),
                      ),
                    ],
                  ),
                  if (_showQr) ...[
                    const SizedBox(height: 16),
                    Center(
                      child: UpiQrCard(
                        upiUri: upiUri,
                        caption:
                            '${AppConstants.upiPayeeName}\n${AppConstants.upiId} • ₹${_selectedTier.priceInr}',
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  const Divider(),
                  const SizedBox(height: 10),
                  Text(
                    'After paying ₹${_selectedTier.priceInr}, tap below to send your screenshot + Device ID ($myDeviceCode) on Telegram (${AppConstants.supportTelegramHandle}) to receive your 1-Device Locked Key.',
                    style: TextStyle(fontSize: 12.5, height: 1.45, color: c.muted),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => _openTelegram(myDeviceCode),
                    icon: const Icon(Icons.send_rounded, size: 17),
                    label: const Text(
                      'Send Screenshot on Telegram (${AppConstants.supportTelegramHandle})',
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: _openSupportEmail,
                    icon: const Icon(Icons.mail_outline_rounded, size: 17),
                    label: const Text(
                      'Issue or Query? Email ${AppConstants.supportEmail}',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '3. Activate License Key',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _keyController,
                    maxLines: 3,
                    minLines: 2,
                    decoration: InputDecoration(
                      labelText: 'Pro License Key (1-Device Locked)',
                      hintText: 'YTF1....',
                      helperText: 'Locked to $myDeviceCode',
                      suffixIcon: IconButton(
                        tooltip: 'Paste',
                        onPressed: _pasteKey,
                        icon: const Icon(Icons.content_paste_rounded),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _activating ? null : _activateKey,
                    icon: _activating
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.verified_outlined, size: 19),
                    label: Text(_activating ? 'Verifying...' : 'Activate Pro License'),
                  ),
                ],
              ),
            ),
          ),
        ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BenefitRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _BenefitRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Row(
      children: [
        Icon(icon, size: 18, color: c.ink),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 13.5, color: c.ink),
          ),
        ),
      ],
    );
  }
}
