import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/download_item.dart';
import '../providers/downloads_provider.dart';
import '../providers/navigation_provider.dart';

/// Checks for an existing duplicate download and prompts the user before re-queuing.
/// Returns `true` if download should proceed, `false` if skipped or opened existing.
Future<bool> confirmDuplicateIfAny(
  BuildContext context,
  WidgetRef ref, {
  required String pageUrl,
  required String mediaKind,
  required String qualityLabel,
  required String format,
  bool isPrivate = false,
}) async {
  final notifier = ref.read(downloadsProvider.notifier);
  final existing = notifier.findDuplicate(
    pageUrl: pageUrl,
    mediaKind: mediaKind,
    qualityLabel: qualityLabel,
    format: format,
    isPrivate: isPrivate,
  );
  if (existing == null || !context.mounted) return true;

  final isCompleted = existing.status == DownloadStatus.completed;
  final scopeLabel = isPrivate ? 'your Private Folder' : 'your history';
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(isCompleted ? 'Already Downloaded' : 'Already in Queue'),
      content: Text(
        isCompleted
            ? '"${existing.title}" ($qualityLabel • $format) is already in $scopeLabel.'
            : '"${existing.title}" ($qualityLabel • $format) is already active or paused.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop('cancel'),
          child: const Text('Cancel'),
        ),
        if (isCompleted && !isPrivate)
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('open'),
            child: const Text('Open File'),
          )
        else if (!isCompleted)
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('view'),
            child: const Text('View Queue'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop('again'),
          child: const Text('Download Again'),
        ),
      ],
    ),
  );

  if (result == 'open') {
    await notifier.openItem(existing);
    return false;
  }
  if (result == 'view') {
    ref.read(navigationTabProvider.notifier).selectTab(1);
    return false;
  }
  return result == 'again';
}
