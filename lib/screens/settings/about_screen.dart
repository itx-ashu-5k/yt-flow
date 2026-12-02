import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/settings_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/update_dialog.dart';
import '../../widgets/upi_qr_card.dart';
import '../../widgets/yt_flow_logo.dart';

/// About YT Flow screen showing branding, update checker, direct UPI support, developer website & contacts.
class AboutScreen extends ConsumerStatefulWidget {
  const AboutScreen({super.key});

  @override
  ConsumerState<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends ConsumerState<AboutScreen> {
  bool _checkingUpdates = false;
  int _selectedSupportAmt = 51;
  bool _customAmountMode = false;
  bool _showSupportQr = false;
  final TextEditingController _customAmtController = TextEditingController();

  @override
  void dispose() {
    _customAmtController.dispose();
    super.dispose();
  }

  String _effectiveSupportAmount() {
    if (_customAmountMode) {
      final parsed = int.tryParse(_customAmtController.text.trim());
      if (parsed != null && parsed > 0) return parsed.toString();
      return '';
    }
    return _selectedSupportAmt.toString();
  }

  Future<void> _donateViaUpi() async {
    final amt = _effectiveSupportAmount();
    final ok = await NativeBridge.instance.openUpiPayment(
      upiId: AppConstants.upiId,
      payeeName: AppConstants.upiPayeeName,
      amount: amt,
      note: 'Support YT Flow',
    );
    if (!ok && mounted) {
      setState(() => _showSupportQr = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No UPI app opened — scan QR or copy ${AppConstants.upiId}'),
        ),
      );
    }
  }

  Future<void> _copyUpiId() async {
    await Clipboard.setData(const ClipboardData(text: AppConstants.upiId));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Copied UPI ID: ${AppConstants.upiId}')),
      );
    }
  }

  Future<void> _openTelegramSupport() async {
    final ok =
        await NativeBridge.instance.openExternalUrl(AppConstants.supportTelegramUrl);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Telegram: ${AppConstants.supportTelegramHandle}')),
      );
    }
  }

  Future<void> _openEmailSupport() async {
    final ok = await NativeBridge.instance.openEmailSupport(
      email: AppConstants.supportEmail,
      subject: 'YT Flow v${AppConstants.appVersion} Support',
    );
    if (!ok && mounted) {
      await Clipboard.setData(const ClipboardData(text: AppConstants.supportEmail));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Email copied: ${AppConstants.supportEmail}'),
        ),
      );
    }
  }

  Future<void> _openWebsite(BuildContext context, String url) async {
    final ok = await NativeBridge.instance.openExternalUrl(url);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open browser')),
      );
    }
  }

  Future<void> _manualUpdateCheck() async {
    if (_checkingUpdates) return;
    setState(() => _checkingUpdates = true);
    try {
      final prompted =
          await checkAndPromptForUpdate(context, ref, manual: true);
      if (!prompted && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('YT Flow is up to date (v${AppConstants.appVersion})'),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to check for updates. Verify internet connection.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _checkingUpdates = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Scaffold(
      appBar: AppBar(title: const Text('About YT Flow')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
              child: Column(
                children: [
                  const YtFlowLogo(size: 104),
                  const SizedBox(height: 16),
                  Text(
                    AppConstants.appName,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Version ${AppConstants.appVersion}',
                    style: TextStyle(fontSize: 13.5, color: c.muted),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: c.softSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.cardBorder),
                    ),
                    child: Text(
                      'Developer: ${AppConstants.developerName}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () {
                      final code = ref.read(settingsProvider).referralCode;
                      _openWebsite(
                        context,
                        AppConstants.buildWebsiteSyncUrl(code),
                      );
                    },
                    icon: const Icon(Icons.public_rounded, size: 18),
                    label: const Text('YT Flow Official Website'),
                  ),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: () =>
                        _openWebsite(context, AppConstants.developerWebsite),
                    icon: const Icon(Icons.language_rounded, size: 18),
                    label: const Text('Visit Developer Website'),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    AppConstants.developerWebsite,
                    style: TextStyle(fontSize: 12, color: c.muted),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Ad-free utility — up to 1080p & MP3 downloads are free for everyone, with optional YT Flow Pro & direct UPI support.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, height: 1.45, color: c.muted),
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
                  Row(
                    children: [
                      Icon(Icons.local_cafe_outlined, color: c.ink, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        'Support Developer (Direct UPI)',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Buy ${AppConstants.upiPayeeName} a chai via PhonePe, GPay or Paytm (0% fee).',
                    style: TextStyle(fontSize: 12.5, color: c.muted),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final amt in AppConstants.donationAmountsInr)
                        ChoiceChip(
                          label: Text('₹$amt'),
                          selected: !_customAmountMode && _selectedSupportAmt == amt,
                          onSelected: (_) => setState(() {
                            _customAmountMode = false;
                            _selectedSupportAmt = amt;
                          }),
                        ),
                      ChoiceChip(
                        label: const Text('Custom'),
                        selected: _customAmountMode,
                        onSelected: (_) =>
                            setState(() => _customAmountMode = true),
                      ),
                    ],
                  ),
                  if (_customAmountMode) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _customAmtController,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Amount (INR)',
                        prefixText: '₹ ',
                        hintText: '100',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _donateViaUpi,
                    icon: const Icon(Icons.account_balance_wallet_outlined, size: 18),
                    label: Text(
                      _effectiveSupportAmount().isEmpty
                          ? 'Pay via UPI'
                          : 'Support ₹${_effectiveSupportAmount()} via UPI',
                    ),
                  ),
                  const SizedBox(height: 8),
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
                          onPressed: () =>
                              setState(() => _showSupportQr = !_showSupportQr),
                          icon: const Icon(Icons.qr_code_rounded, size: 16),
                          label: Text(_showSupportQr ? 'Hide QR' : 'Show QR'),
                        ),
                      ),
                    ],
                  ),
                  if (_showSupportQr) ...[
                    const SizedBox(height: 14),
                    Center(
                      child: UpiQrCard(
                        upiUri: AppConstants.buildUpiUri(
                          amount: _effectiveSupportAmount(),
                          note: 'Support YT Flow',
                        ),
                        caption:
                            '${AppConstants.upiPayeeName}\n${AppConstants.upiId}',
                        size: 160,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.send_rounded),
                  title: const Text('Telegram Support'),
                  subtitle: const Text(AppConstants.supportTelegramHandle),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: _openTelegramSupport,
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.mail_outline_rounded),
                  title: const Text('Email Support'),
                  subtitle: const Text(AppConstants.supportEmail),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: _openEmailSupport,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.system_update_outlined),
                  title: const Text('Check for Updates'),
                  subtitle: Text(
                    _checkingUpdates
                        ? 'Checking release channel...'
                        : 'Current build: v${AppConstants.appVersion}',
                  ),
                  trailing: _checkingUpdates
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                  onTap: _checkingUpdates ? null : _manualUpdateCheck,
                ),
                const Divider(),
                const ListTile(
                  leading: Icon(Icons.bolt_rounded),
                  title: Text('Lightweight Media Engine'),
                  subtitle: Text(
                    'Powered by NewPipeExtractor (GPLv3+), Android MediaMuxer, MediaCodec & LAME MP3 (LGPL).',
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.article_outlined),
                  title: const Text('Open-Source Licenses'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    showLicensePage(
                      context: context,
                      applicationName: AppConstants.appName,
                      applicationVersion: AppConstants.appVersion,
                      applicationLegalese:
                          'Developed by ${AppConstants.developerName}',
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
