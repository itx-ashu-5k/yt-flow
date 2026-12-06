import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/download_item.dart';
import '../../providers/downloads_provider.dart';
import '../../providers/media_player_provider.dart';
import '../../providers/private_vault_provider.dart';
import '../../services/native_bridge.dart';
import '../../widgets/built_in_player_overlay.dart';
import '../../widgets/delete_download_dialog.dart';
import '../../widgets/download_item_tile.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/image_preview_dialog.dart';
import '../../widgets/vault_pin_dialogs.dart';

enum _VaultFilter { all, videos, audio, images, files }

/// PIN-locked Private Folder storing hidden downloaded Videos, Audio & Photos in sandboxed storage.
class PrivateFolderScreen extends ConsumerStatefulWidget {
  const PrivateFolderScreen({super.key});

  @override
  ConsumerState<PrivateFolderScreen> createState() =>
      _PrivateFolderScreenState();
}

class _PrivateFolderScreenState extends ConsumerState<PrivateFolderScreen>
    with WidgetsBindingObserver {
  bool _unlocked = false;
  bool _verifying = false;
  bool _suppressNextPauseLock = false;
  bool _importing = false;
  String _enteredPin = '';
  String? _pinError;
  int _lockoutSeconds = 0;
  Timer? _lockoutTimer;

  _VaultFilter _filter = _VaultFilter.all;
  String _searchQuery = '';
  MediaPlayerNotifier? _playerNotifier;
  bool _hasActivePrivatePlayback = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _playerNotifier = ref.read(mediaPlayerProvider.notifier);
    unawaited(NativeBridge.instance.setSecureScreen(true).catchError((_) {}));
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncStatus());
  }

  Future<void> _syncStatus() async {
    final status = await ref.read(privateVaultProvider.notifier).refresh();
    if (!mounted) return;
    if (status.lockoutRemainingMs > 0) {
      _startLockoutCountdown(status.lockoutRemainingMs);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_suppressNextPauseLock) {
      _lockNow(closePrivatePlayer: true);
    }
  }

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(NativeBridge.instance.setSecureScreen(false).catchError((_) {}));
    final notifier = _playerNotifier;
    if (_hasActivePrivatePlayback && notifier != null) {
      unawaited(notifier.close().catchError((_) {}));
    }
    super.dispose();
  }

  void _lockNow({bool closePrivatePlayer = true}) {
    if (closePrivatePlayer) {
      final isPriv = mounted
          ? (ref.read(mediaPlayerProvider).currentItem?.isPrivate ?? false)
          : _hasActivePrivatePlayback;
      final notifier = _playerNotifier;
      if (isPriv && notifier != null) {
        unawaited(notifier.close().catchError((_) {}));
      }
    }
    if (!mounted) return;
    setState(() {
      _unlocked = false;
      _enteredPin = '';
      _pinError = null;
    });
  }

  void _startLockoutCountdown(int remainingMs) {
    _lockoutTimer?.cancel();
    final secs = ((remainingMs + 999) ~/ 1000).clamp(1, 300);
    setState(() => _lockoutSeconds = secs);
    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_lockoutSeconds <= 1) {
        timer.cancel();
        setState(() {
          _lockoutSeconds = 0;
          _pinError = null;
        });
        ref.read(privateVaultProvider.notifier).refresh();
      } else {
        setState(() => _lockoutSeconds -= 1);
      }
    });
  }

  void _onDigitTap(String digit) {
    if (_verifying || _lockoutSeconds > 0 || _enteredPin.length >= 4) return;
    final next = '$_enteredPin$digit';
    setState(() {
      _enteredPin = next;
      _pinError = null;
    });
    if (next.length == 4) {
      unawaited(_verifyPin(next));
    }
  }

  void _onBackspace() {
    if (_verifying || _enteredPin.isEmpty) return;
    setState(() {
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
      _pinError = null;
    });
  }

  Future<void> _verifyPin(String pin) async {
    setState(() => _verifying = true);
    try {
      final res = await ref.read(privateVaultProvider.notifier).verifyPin(pin);
      if (!mounted) return;
      if (res.ok) {
        setState(() {
          _verifying = false;
          _unlocked = true;
          _enteredPin = '';
          _pinError = null;
        });
      } else {
        if (res.lockoutRemainingMs > 0) {
          _startLockoutCountdown(res.lockoutRemainingMs);
        }
        setState(() {
          _verifying = false;
          _enteredPin = '';
          _pinError = res.error.isNotEmpty ? res.error : 'Incorrect 4-digit PIN.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _verifying = false;
          _enteredPin = '';
          _pinError = e.toString();
        });
      }
    }
  }

  Future<void> _openFirstTimeSetup() async {
    final created = await showVaultSetupPinDialog(context, ref);
    if (!mounted) return;
    if (created) {
      setState(() {
        _unlocked = true;
        _enteredPin = '';
        _pinError = null;
      });
    }
  }

  Future<void> _openForgotPinFlow() async {
    final reset = await showVaultResetPinDialog(context, ref);
    if (!mounted) return;
    if (reset) {
      setState(() {
        _unlocked = false;
        _enteredPin = '';
        _pinError = null;
        _lockoutSeconds = 0;
      });
      _lockoutTimer?.cancel();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vault PIN reset successfully.'),
        ),
      );
    }
  }

  Future<void> _pickAndHideFromPhone() async {
    if (_importing) return;
    setState(() => _importing = true);
    List<Map<dynamic, dynamic>> picked = const [];
    _suppressNextPauseLock = true;
    try {
      picked = await NativeBridge.instance.vaultPickAndHideMedia();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick media: $e')),
        );
      }
    } finally {
      _suppressNextPauseLock = false;
    }

    if (!mounted) return;
    setState(() => _importing = false);
    if (picked.isEmpty) return;

    final sourceUris = await ref
        .read(downloadsProvider.notifier)
        .importExternalFilesToPrivate(picked);
    if (!mounted) return;

    final count = picked.length;
    if (sourceUris.isNotEmpty) {
      final removeOrig = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Hidden $count Item${count == 1 ? '' : 's'}'),
          content: Text(
            'Successfully copied $count file${count == 1 ? '' : 's'} into your Private Folder. Do you also want to delete the original copy from Gallery / Phone Storage?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Keep Original'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Delete Original'),
            ),
          ],
        ),
      );
      if (removeOrig == true && mounted) {
        _suppressNextPauseLock = true;
        int deleted = 0;
        try {
          deleted = await NativeBridge.instance.vaultDeleteExternalUris(sourceUris);
        } finally {
          _suppressNextPauseLock = false;
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                deleted > 0
                    ? 'Hidden in Private Folder & removed $deleted original file(s).'
                    : 'Saved in Private Folder (original file could not be deleted automatically).',
              ),
            ),
          );
        }
        return;
      }
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Hidden $count item${count == 1 ? '' : 's'} inside Private Folder'),
        ),
      );
    }
  }

  Future<void> _handleMenuAction(String action) async {
    switch (action) {
      case 'change_pin':
        final changed = await showVaultChangePinDialog(context, ref);
        if (changed && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('4-digit PIN updated successfully.')),
          );
        }
      case 'update_question':
        final saved = await showVaultUpdateQuestionDialog(context, ref);
        if (saved && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Security question updated.')),
          );
        }
      case 'reset_pin':
        await _openForgotPinFlow();
      case 'wipe_files':
        await _confirmWipeAllFiles();
    }
  }

  Future<void> _confirmWipeAllFiles() async {
    final c = context.ytColors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Wipe All Private Files'),
        content: const Text(
          'Permanently delete every video, audio track, and photo inside your Private Folder? Your 4-digit PIN stays active.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: c.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete All'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(privateVaultProvider.notifier).wipeAndReset(keepPin: true);
    await ref.read(downloadsProvider.notifier).removePrivateCompletedFromState();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All private files wiped cleanly.')),
      );
    }
  }

  Future<void> _unhideItem(DownloadItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Move to Public Downloads?'),
        content: Text(
          'Move "${item.title}" out of Private Folder into your normal YT Flow Downloads / Gallery folder?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Move to Gallery'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(downloadsProvider.notifier).movePrivateItemToPublic(item);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Moved "${item.title}" to Gallery / History')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not move file: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final status = ref.watch(privateVaultProvider);
    final playerState = ref.watch(mediaPlayerProvider);
    final isPrivatePlaying =
        playerState.isActive && (playerState.currentItem?.isPrivate ?? false);
    _hasActivePrivatePlayback = isPrivatePlaying;
    final hasExpandedPrivatePlayer = isPrivatePlaying &&
        playerState.displayMode != PlayerDisplayMode.mini;
    final hasMiniPrivatePlayer = isPrivatePlaying &&
        playerState.displayMode == PlayerDisplayMode.mini &&
        !(playerState.currentItem?.isVideo ?? false);

    return PopScope(
      canPop: !hasExpandedPrivatePlayer,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final playerNotifier = ref.read(mediaPlayerProvider.notifier);
        if (playerState.displayMode == PlayerDisplayMode.fullscreen ||
            (playerState.currentItem?.isVideo ?? false)) {
          playerNotifier.close();
        } else if (hasExpandedPrivatePlayer) {
          playerNotifier.minimize();
        }
      },
      child: Stack(
        children: [
          Scaffold(
            appBar: AppBar(
              title: const Text('Private Folder'),
              actions: [
                if (status.hasPin && _unlocked) ...[
                  IconButton(
                    tooltip: 'Hide from Phone Storage',
                    onPressed: _importing ? null : _pickAndHideFromPhone,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                  ),
                  IconButton(
                    tooltip: 'Lock Private Folder',
                    onPressed: () => _lockNow(closePrivatePlayer: true),
                    icon: const Icon(Icons.lock_rounded),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Vault Settings',
                    onSelected: _handleMenuAction,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'change_pin',
                        child: Text('Change 4-Digit PIN'),
                      ),
                      const PopupMenuItem(
                        value: 'update_question',
                        child: Text('Update Security Question'),
                      ),
                      const PopupMenuItem(
                        value: 'reset_pin',
                        child: Text('Reset / Forgot PIN'),
                      ),
                      PopupMenuItem(
                        value: 'wipe_files',
                        child: Text(
                          'Wipe All Private Files',
                          style: TextStyle(color: c.danger),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: !status.hasPin
                        ? _buildSetupBody(context)
                        : (!_unlocked
                            ? _buildPinLockBody(context)
                            : _buildUnlockedVaultBody(context)),
                  ),
                  if (hasMiniPrivatePlayer) const BuiltInPlayerOverlay(),
                ],
              ),
            ),
          ),
          if (hasExpandedPrivatePlayer) const BuiltInPlayerOverlay(),
        ],
      ),
    );
  }

  Widget _buildSetupBody(BuildContext context) {
    final c = context.ytColors;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: c.softSurface,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.cardBorder),
                  ),
                  child: Icon(Icons.lock_outline_rounded, size: 30, color: c.ink),
                ),
                const SizedBox(height: 16),
                Text(
                  'Create Your Private Folder',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Set a 4-digit PIN to keep private YouTube, Instagram, and Facebook downloads completely hidden from Gallery, File Manager, and History.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: c.muted, height: 1.45),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _openFirstTimeSetup,
                    icon: const Icon(Icons.pin_rounded),
                    label: const Text('Create 4-Digit Vault PIN'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPinLockBody(BuildContext context) {
    final c = context.ytColors;
    final lockedOut = _lockoutSeconds > 0;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: c.softSurface,
                shape: BoxShape.circle,
                border: Border.all(color: c.cardBorder),
              ),
              child: Icon(Icons.lock_rounded, size: 25, color: c.ink),
            ),
            const SizedBox(height: 10),
            Text(
              'Enter 4-Digit PIN',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              'Unlock YT Flow Private Folder',
              style: TextStyle(fontSize: 12.5, color: c.muted),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(4, (idx) {
                final filled = idx < _enteredPin.length;
                final hasErr = _pinError != null && !filled;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: filled ? c.ink : Colors.transparent,
                    border: Border.all(
                      color: hasErr ? c.danger : (filled ? c.ink : c.muted),
                      width: 2,
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 24,
              child: Center(
                child: lockedOut
                    ? Text(
                        'Locked for $_lockoutSeconds sec after too many attempts',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: c.danger,
                        ),
                      )
                    : (_pinError != null
                        ? Text(
                            _pinError!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: c.danger,
                            ),
                          )
                        : (_verifying
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const SizedBox.shrink())),
              ),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 272),
              child: Column(
                children: [
                  for (final row in const [
                    ['1', '2', '3'],
                    ['4', '5', '6'],
                    ['7', '8', '9'],
                    ['reset', '0', 'back'],
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: row.map((token) {
                          if (token == 'reset') {
                            return _KeypadActionButton(
                              key: const Key('vault_key_clear'),
                              tooltip: 'Clear PIN input',
                              icon: Icons.clear_rounded,
                              onTap: (_verifying || _enteredPin.isEmpty)
                                  ? null
                                  : () => setState(() {
                                        _enteredPin = '';
                                        _pinError = null;
                                      }),
                            );
                          }
                          if (token == 'back') {
                            return _KeypadActionButton(
                              key: const Key('vault_key_back'),
                              tooltip: 'Backspace',
                              icon: Icons.backspace_outlined,
                              onTap: (_verifying || _enteredPin.isEmpty)
                                  ? null
                                  : _onBackspace,
                            );
                          }
                          return _KeypadDigitButton(
                            key: Key('vault_key_$token'),
                            digit: token,
                            enabled: !lockedOut && !_verifying,
                            onTap: () => _onDigitTap(token),
                          );
                        }).toList(),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: _verifying ? null : _openForgotPinFlow,
              icon: const Icon(Icons.lock_reset_rounded, size: 18),
              label: const Text('Forgot or Reset PIN?'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnlockedVaultBody(BuildContext context) {
    final c = context.ytColors;
    final notifier = ref.read(downloadsProvider.notifier);
    final allPrivate = ref
        .watch(downloadsProvider)
        .where((e) => e.isPrivate)
        .toList();
    final activePrivate = allPrivate
        .where(
          (e) =>
              e.status.isActive ||
              e.status == DownloadStatus.paused ||
              e.status == DownloadStatus.failed,
        )
        .toList();
    final completedPrivate = allPrivate
        .where((e) => e.status == DownloadStatus.completed)
        .toList();

    final videoCount = completedPrivate.where((e) => e.isVideo).length;
    final audioCount = completedPrivate.where((e) => e.isAudio).length;
    final imageCount = completedPrivate.where((e) => e.isImage).length;
    final fileCount = completedPrivate.where((e) => e.isDocument).length;
    final totalBytes =
        completedPrivate.fold<int>(0, (sum, e) => sum + e.totalBytes);

    final filtered = completedPrivate.where((item) {
      if (_filter == _VaultFilter.videos && !item.isVideo) return false;
      if (_filter == _VaultFilter.audio && !item.isAudio) return false;
      if (_filter == _VaultFilter.images && !item.isImage) return false;
      if (_filter == _VaultFilter.files && !item.isDocument) return false;
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        return item.title.toLowerCase().contains(q) ||
            item.uploader.toLowerCase().contains(q) ||
            item.format.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Card(
                color: c.heroBackground,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: c.heroBorder, width: 1),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.shield_rounded,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${completedPrivate.length} Private Item${completedPrivate.length == 1 ? '' : 's'}',
                              style: TextStyle(
                                color: c.heroForeground,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${Formatters.bytes(totalBytes)} • Hidden from Gallery & History',
                              style: TextStyle(
                                color: c.heroForeground.withValues(alpha: 0.78),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.16),
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: _importing ? null : _pickAndHideFromPhone,
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: Text(_importing ? '...' : 'Hide File'),
                      ),
                    ],
                  ),
                ),
              ),
              if (activePrivate.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  'Private Queue (${activePrivate.length})',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: activePrivate.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final item = activePrivate[idx];
                    return DownloadItemTile(
                      item: item,
                      onPause: () => notifier.pauseDownload(item.id),
                      onResumeOrRetry: () => notifier.resumeOrRetry(item),
                      onCancel: () => notifier.cancelDownload(item.id),
                      onDelete: () =>
                          confirmAndDeleteDownload(context, ref, item),
                    );
                  },
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                onChanged: (val) => setState(() => _searchQuery = val),
                decoration: InputDecoration(
                  hintText: 'Search private videos, audio & photos...',
                  prefixIcon: Icon(Icons.search_rounded, color: c.muted),
                ),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: Text('All (${completedPrivate.length})'),
                      selected: _filter == _VaultFilter.all,
                      onSelected: (_) =>
                          setState(() => _filter = _VaultFilter.all),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Videos ($videoCount)'),
                      selected: _filter == _VaultFilter.videos,
                      onSelected: (_) =>
                          setState(() => _filter = _VaultFilter.videos),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Audio ($audioCount)'),
                      selected: _filter == _VaultFilter.audio,
                      onSelected: (_) =>
                          setState(() => _filter = _VaultFilter.audio),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Images ($imageCount)'),
                      selected: _filter == _VaultFilter.images,
                      onSelected: (_) =>
                          setState(() => _filter = _VaultFilter.images),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Files ($fileCount)'),
                      selected: _filter == _VaultFilter.files,
                      onSelected: (_) =>
                          setState(() => _filter = _VaultFilter.files),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (filtered.isEmpty)
                EmptyStateCard(
                  icon: Icons.lock_outline_rounded,
                  title: completedPrivate.isEmpty
                      ? 'Private Folder is Empty'
                      : 'No Matching Private Items',
                  subtitle: completedPrivate.isEmpty
                      ? 'Turn on "Save to Private Folder" when downloading, or import any Video, Music, or Photo from your phone storage.'
                      : 'Try clearing your search or changing the media filter.',
                  action: completedPrivate.isEmpty
                      ? OutlinedButton.icon(
                          onPressed: _importing ? null : _pickAndHideFromPhone,
                          icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                          label: const Text('Hide from Phone Storage'),
                        )
                      : null,
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final item = filtered[idx];
                    return DownloadItemTile(
                      item: item,
                      onOpen: () async {
                        if (item.isDocument) {
                          final opened = await NativeBridge.instance
                              .openFile(item.savedUri, item.mimeType);
                          if (!opened && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'No app found to open this private file.',
                                ),
                              ),
                            );
                          }
                          return;
                        }
                        if (item.isImage) {
                          await showDownloadedImagePreview(context, ref, item);
                          return;
                        }
                        final ok = await ref
                            .read(mediaPlayerProvider.notifier)
                            .openItem(item, completedPrivate);
                        if (!ok && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Could not play private file. It may have been moved or deleted.',
                              ),
                            ),
                          );
                        }
                      },
                      onUnhide: () => _unhideItem(item),
                      onShare: () => notifier.shareItem(item),
                      onDelete: () =>
                          confirmAndDeleteDownload(context, ref, item),
                    );
                  },
                ),
            ]),
          ),
        ),
      ],
    );
  }
}

class _KeypadDigitButton extends StatelessWidget {
  final String digit;
  final bool enabled;
  final VoidCallback onTap;

  const _KeypadDigitButton({
    super.key,
    required this.digit,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Material(
      color: c.softSurface,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: enabled ? onTap : null,
        child: Container(
          width: 60,
          height: 60,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: c.cardBorder),
          ),
          child: Text(
            digit,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: enabled ? c.ink : c.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _KeypadActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  const _KeypadActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 60,
            height: 60,
            child: Icon(
              icon,
              size: 24,
              color: onTap == null ? c.muted.withValues(alpha: 0.4) : c.ink,
            ),
          ),
        ),
      ),
    );
  }
}
