import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/app_theme.dart';
import '../models/download_item.dart';
import '../providers/downloads_provider.dart';

/// Shared confirmation dialog to delete a download item from history or device storage.
Future<void> confirmAndDeleteDownload(
  BuildContext context,
  WidgetRef ref,
  DownloadItem item,
) async {
  final c = context.ytColors;
  final isCompleted = item.status == DownloadStatus.completed;
  final isPrivateCompleted = item.isPrivate && isCompleted;

  final action = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        isPrivateCompleted
            ? 'Delete Private Media'
            : (isCompleted ? 'Delete Download' : 'Remove Item'),
      ),
      content: Text(
        isPrivateCompleted
            ? 'Permanently delete "${item.title}" from your Private Folder?'
            : (isCompleted
                ? 'Remove "${item.title}" from YT Flow history only, or also delete the saved file from your device?'
                : 'Remove "${item.title}" from your downloads list?'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop('cancel'),
          child: const Text('Cancel'),
        ),
        if (isCompleted && !item.isPrivate)
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('history'),
            child: const Text('History Only'),
          ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: c.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(ctx).pop(isCompleted ? 'device' : 'history'),
          child: Text(
            isPrivateCompleted
                ? 'Delete Permanently'
                : (isCompleted ? 'Delete File' : 'Remove'),
          ),
        ),
      ],
    ),
  );

  if (action == 'history') {
    await ref
        .read(downloadsProvider.notifier)
        .deleteItem(item, deleteFromDevice: false);
  } else if (action == 'device') {
    await ref
        .read(downloadsProvider.notifier)
        .deleteItem(item, deleteFromDevice: true);
  }
}
