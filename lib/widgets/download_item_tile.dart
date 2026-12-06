import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../models/download_item.dart';

/// Card representing an active, paused, completed, or failed download item.
class DownloadItemTile extends StatelessWidget {
  final DownloadItem item;
  final VoidCallback? onPause;
  final VoidCallback? onResumeOrRetry;
  final VoidCallback? onCancel;
  final VoidCallback? onOpen;
  final VoidCallback? onShare;
  final VoidCallback? onDelete;
  final VoidCallback? onUnhide;
  final VoidCallback? onHideToPrivate;
  final bool maskSensitiveDetails;

  const DownloadItemTile({
    super.key,
    required this.item,
    this.onPause,
    this.onResumeOrRetry,
    this.onCancel,
    this.onOpen,
    this.onShare,
    this.onDelete,
    this.onUnhide,
    this.onHideToPrivate,
    this.maskSensitiveDetails = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final status = item.status;
    final pct = (item.progress * 100).clamp(0, 100).toInt();
    final masked = maskSensitiveDetails && item.isPrivate;

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: status == DownloadStatus.completed ? onOpen : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ThumbnailBox(item: item, masked: masked),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          masked ? '🔒 Private Download' : item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          masked ? 'Destination: Private Folder' : item.uploader,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _TagChip(
                              label: '${item.qualityLabel} • ${item.format}',
                              bg: c.softSurface,
                              fg: c.ink,
                              border: c.cardBorder,
                            ),
                            _TagChip(
                              label: _statusLabel(status),
                              bg: _statusColor(c, status).withValues(alpha: 0.12),
                              fg: _statusColor(c, status),
                              border: _statusColor(c, status).withValues(alpha: 0.25),
                            ),
                            if (item.totalBytes > 0)
                              _TagChip(
                                label: status == DownloadStatus.completed
                                    ? Formatters.bytes(item.totalBytes)
                                    : '${Formatters.bytes(item.downloadedBytes)} / ${Formatters.bytes(item.totalBytes)}',
                                bg: c.softSurface,
                                fg: c.muted,
                                border: c.cardBorder,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (status.isActive || status == DownloadStatus.paused) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: status == DownloadStatus.queued && item.progress == 0
                        ? null
                        : item.progress.clamp(0.0, 1.0),
                    minHeight: 6,
                    backgroundColor: c.softSurface,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      status == DownloadStatus.paused ? c.warning : c.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        item.phaseText.isNotEmpty
                            ? item.phaseText
                            : _statusLabel(status),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.muted),
                      ),
                    ),
                    Text(
                      item.speedBps > 0
                          ? '$pct% • ${Formatters.speed(item.speedBps)}'
                          : '$pct%',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                  ],
                ),
              ],
              if (status == DownloadStatus.failed &&
                  item.errorMessage.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  item.errorMessage,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: c.danger),
                ),
              ],
              const SizedBox(height: 10),
              const Divider(),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 2,
                  runSpacing: 0,
                  children: [
                  if (status.isActive) ...[
                    TextButton.icon(
                      onPressed: onPause,
                      icon: const Icon(Icons.pause_rounded, size: 18),
                      label: const Text('Pause'),
                    ),
                    TextButton.icon(
                      onPressed: onCancel,
                      icon: Icon(Icons.close_rounded, size: 18, color: c.danger),
                      label: Text('Cancel', style: TextStyle(color: c.danger)),
                    ),
                  ] else if (status == DownloadStatus.paused) ...[
                    TextButton.icon(
                      onPressed: onResumeOrRetry,
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('Resume'),
                    ),
                    TextButton.icon(
                      onPressed: onCancel,
                      icon: Icon(Icons.close_rounded, size: 18, color: c.danger),
                      label: Text('Cancel', style: TextStyle(color: c.danger)),
                    ),
                  ] else if (status == DownloadStatus.failed) ...[
                    TextButton.icon(
                      onPressed: onResumeOrRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Retry'),
                    ),
                    TextButton.icon(
                      onPressed: onDelete,
                      icon: Icon(Icons.delete_outline_rounded, size: 18, color: c.danger),
                      label: Text('Remove', style: TextStyle(color: c.danger)),
                    ),
                  ] else if (status == DownloadStatus.completed) ...[
                    TextButton.icon(
                      onPressed: onOpen,
                      icon: Icon(
                        item.isDocument
                            ? Icons.description_rounded
                            : (item.isImage
                                ? Icons.image_rounded
                                : (item.isAudio
                                    ? Icons.music_note_rounded
                                    : Icons.play_circle_outline_rounded)),
                        size: 17,
                      ),
                      label: Text(
                        item.isDocument
                            ? 'Open'
                            : (item.isImage ? 'View' : 'Play'),
                      ),
                    ),
                    if (onUnhide != null)
                      TextButton.icon(
                        onPressed: onUnhide,
                        icon: const Icon(Icons.lock_open_rounded, size: 17),
                        label: const Text('Unhide'),
                      ),
                    if (onHideToPrivate != null)
                      TextButton.icon(
                        onPressed: onHideToPrivate,
                        icon: const Icon(Icons.lock_outline_rounded, size: 17),
                        label: const Text('Hide'),
                      ),
                    if (onShare != null)
                      TextButton.icon(
                        onPressed: onShare,
                        icon: const Icon(Icons.share_rounded, size: 17),
                        label: const Text('Share'),
                      ),
                    TextButton.icon(
                      onPressed: onDelete,
                      icon: Icon(Icons.delete_outline_rounded, size: 18, color: c.danger),
                      label: Text('Delete', style: TextStyle(color: c.danger)),
                    ),
                  ],
                ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _statusLabel(DownloadStatus status) {
    return switch (status) {
      DownloadStatus.queued => 'Queued',
      DownloadStatus.downloading => 'Downloading',
      DownloadStatus.merging => 'Merging',
      DownloadStatus.encoding => 'Encoding MP3',
      DownloadStatus.paused => 'Paused',
      DownloadStatus.completed => 'Completed',
      DownloadStatus.failed => 'Failed',
      DownloadStatus.cancelled => 'Cancelled',
    };
  }

  Color _statusColor(YtFlowColors c, DownloadStatus status) {
    return switch (status) {
      DownloadStatus.completed => c.success,
      DownloadStatus.failed || DownloadStatus.cancelled => c.danger,
      DownloadStatus.paused => c.warning,
      _ => c.ink,
    };
  }
}

class _ThumbnailBox extends StatelessWidget {
  final DownloadItem item;
  final bool masked;

  const _ThumbnailBox({required this.item, this.masked = false});

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 86,
        height: 58,
        color: c.softSurface,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (masked)
              Icon(Icons.lock_rounded, color: c.ink)
            else if (item.thumbnailUrl.isNotEmpty)
              Image.network(
                item.thumbnailUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Icon(
                  item.isDocument
                      ? Icons.description_rounded
                      : (item.isImage
                          ? Icons.image_rounded
                          : (item.isVideo
                              ? Icons.movie_rounded
                              : Icons.music_note_rounded)),
                  color: c.muted,
                ),
              )
            else
              Icon(
                item.isDocument
                    ? Icons.description_rounded
                    : (item.isImage
                        ? Icons.image_rounded
                        : (item.isVideo
                            ? Icons.movie_rounded
                            : Icons.music_note_rounded)),
                color: c.muted,
              ),
            Positioned(
              right: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Icon(
                  item.isDocument
                      ? Icons.insert_drive_file_rounded
                      : (item.isImage
                          ? Icons.photo_camera_rounded
                          : (item.isVideo
                              ? Icons.videocam_rounded
                              : Icons.headphones_rounded)),
                  size: 12,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;
  final Color border;

  const _TagChip({
    required this.label,
    required this.bg,
    required this.fg,
    required this.border,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
