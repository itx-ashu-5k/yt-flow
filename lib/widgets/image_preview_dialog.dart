import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/download_item.dart';
import '../providers/downloads_provider.dart';
import '../services/native_bridge.dart';

/// Opens a monochrome fullscreen pinch-to-zoom viewer for downloaded photos.
Future<void> showDownloadedImagePreview(
  BuildContext context,
  WidgetRef ref,
  DownloadItem item,
) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.94),
    useSafeArea: false,
    builder: (ctx) => _ImagePreviewDialog(item: item, ref: ref),
  );
}

class _ImagePreviewDialog extends StatefulWidget {
  final DownloadItem item;
  final WidgetRef ref;

  const _ImagePreviewDialog({required this.item, required this.ref});

  @override
  State<_ImagePreviewDialog> createState() => _ImagePreviewDialogState();
}

class _ImagePreviewDialogState extends State<_ImagePreviewDialog> {
  late final Future<Uint8List?> _bytesFuture;

  @override
  void initState() {
    super.initState();
    _bytesFuture = NativeBridge.instance.readMediaBytes(widget.item.savedUri);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final downloadsNotifier = widget.ref.read(downloadsProvider.notifier);

    return Dialog.fullscreen(
      backgroundColor: const Color(0xFF08080A),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${item.uploader} • ${item.qualityLabel} • ${item.format}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFA1A1AA),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<Uint8List?>(
                future: _bytesFuture,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    );
                  }
                  final bytes = snap.data;
                  if (bytes == null || bytes.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.broken_image_outlined,
                            color: Color(0xFFA1A1AA),
                            size: 48,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Preview unavailable in-app',
                            style: TextStyle(color: Colors.white, fontSize: 14),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Color(0xFF3F3F46)),
                            ),
                            onPressed: () => downloadsNotifier.openItem(item),
                            icon: const Icon(Icons.open_in_new_rounded, size: 18),
                            label: const Text('Open in Gallery'),
                          ),
                        ],
                      ),
                    );
                  }
                  return InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 4.5,
                    child: Center(
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: const Color(0xFF141418),
                        side: const BorderSide(color: Color(0xFF2E2E38)),
                      ),
                      onPressed: () => downloadsNotifier.shareItem(item),
                      icon: const Icon(Icons.share_rounded, size: 18),
                      label: const Text('Share Photo'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF08080A),
                      ),
                      onPressed: () => downloadsNotifier.openItem(item),
                      icon: const Icon(Icons.photo_library_outlined, size: 18),
                      label: const Text('Open Gallery'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
