import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/download_item.dart';
import '../../providers/downloads_provider.dart';
import '../../services/native_bridge.dart';

/// Storage overview & cleanup tools for YT Flow downloads and temporary buffers.
class StorageManagementScreen extends ConsumerStatefulWidget {
  const StorageManagementScreen({super.key});

  @override
  ConsumerState<StorageManagementScreen> createState() =>
      _StorageManagementScreenState();
}

class _StorageManagementScreenState
    extends ConsumerState<StorageManagementScreen> {
  StorageInfo _info = const StorageInfo(tempCacheBytes: 0, freeBytes: 0);
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    try {
      final res = await NativeBridge.instance.getStorageInfo();
      if (mounted) {
        setState(() {
          _info = res;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _clearCache() async {
    final cleared = await NativeBridge.instance.clearTempCache();
    await _loadInfo();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Cleared ${Formatters.bytes(cleared)} temporary cache')),
    );
  }

  Future<void> _deleteAllDownloads() async {
    final c = context.ytColors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete All Downloaded Media'),
        content: const Text(
          'This will permanently delete all completed video and audio files saved by YT Flow from your device storage.',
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
    if (ok == true) {
      await ref.read(downloadsProvider.notifier).deleteAllCompletedFiles();
      await _loadInfo();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Deleted all completed media files')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final completed = ref
        .watch(downloadsProvider)
        .where((e) => !e.isPrivate && e.status == DownloadStatus.completed)
        .toList();
    final videoBytes = completed
        .where((e) => e.isVideo)
        .fold<int>(0, (sum, e) => sum + e.totalBytes);
    final audioBytes = completed
        .where((e) => e.isAudio)
        .fold<int>(0, (sum, e) => sum + e.totalBytes);
    final imageBytes = completed
        .where((e) => e.isImage)
        .fold<int>(0, (sum, e) => sum + e.totalBytes);

    return Scaffold(
      appBar: AppBar(title: const Text('Storage Management')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Storage Breakdown',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _StatRow('Downloaded Videos', Formatters.bytes(videoBytes)),
                  const SizedBox(height: 8),
                  _StatRow('Downloaded Audio', Formatters.bytes(audioBytes)),
                  const SizedBox(height: 8),
                  _StatRow('Downloaded Images', Formatters.bytes(imageBytes)),
                  const SizedBox(height: 8),
                  _StatRow(
                    'Temp Partial Cache',
                    _loading
                        ? 'Calculating...'
                        : Formatters.bytes(_info.tempCacheBytes),
                  ),
                  const SizedBox(height: 8),
                  _StatRow(
                    'Device Free Space',
                    _loading ? 'Checking...' : Formatters.bytes(_info.freeBytes),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _clearCache,
            icon: const Icon(Icons.cleaning_services_rounded),
            label: const Text('Clear Temporary Part Cache'),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: c.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: completed.isEmpty ? null : _deleteAllDownloads,
            icon: const Icon(Icons.delete_forever_rounded),
            label: const Text('Delete All Completed Media Files'),
          ),
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  final String label;
  final String value;

  const _StatRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(fontSize: 13.5, color: c.muted)),
        Text(
          value,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: c.ink,
          ),
        ),
      ],
    );
  }
}
