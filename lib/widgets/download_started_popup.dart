import 'dart:async';

import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';

OverlayEntry? _activePopupEntry;

/// Shows a crisp floating "Download Started" popup that automatically
/// disappears after ~1 second so users get immediate start feedback.
void showDownloadStartedPopup(
  BuildContext context, {
  required String title,
  bool isPrivate = false,
  int count = 1,
  OverlayState? overlayOverride,
}) {
  final overlay =
      overlayOverride ?? Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  _activePopupEntry?.remove();
  _activePopupEntry = null;

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _DownloadStartedBanner(
      title: title,
      isPrivate: isPrivate,
      count: count,
      onDismissed: () {
        if (entry.mounted) {
          entry.remove();
        }
        if (identical(_activePopupEntry, entry)) {
          _activePopupEntry = null;
        }
      },
    ),
  );
  _activePopupEntry = entry;
  overlay.insert(entry);
}

class _DownloadStartedBanner extends StatefulWidget {
  final String title;
  final bool isPrivate;
  final int count;
  final VoidCallback onDismissed;

  const _DownloadStartedBanner({
    required this.title,
    required this.isPrivate,
    required this.count,
    required this.onDismissed,
  });

  @override
  State<_DownloadStartedBanner> createState() => _DownloadStartedBannerState();
}

class _DownloadStartedBannerState extends State<_DownloadStartedBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  Timer? _dismissTimer;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 180),
    );
    _opacity = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
    _slide = Tween<Offset>(
      begin: const Offset(0, -0.3),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    _controller.forward();
    _dismissTimer = Timer(const Duration(milliseconds: 850), _startDismiss);
  }

  Future<void> _startDismiss() async {
    if (_dismissed || !mounted) return;
    _dismissed = true;
    await _controller.reverse();
    if (mounted) {
      widget.onDismissed();
    }
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final heading = widget.isPrivate
        ? (widget.count > 1
            ? 'Private Downloads Started (${widget.count})'
            : 'Private Download Started')
        : (widget.count > 1
            ? 'Downloads Started (${widget.count})'
            : 'Download Started');

    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: SlideTransition(
              position: _slide,
              child: FadeTransition(
                opacity: _opacity,
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 380),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: c.card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: const Color(0xFF16A34A).withValues(alpha: 0.45),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.22),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color:
                                const Color(0xFF16A34A).withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            widget.isPrivate
                                ? Icons.lock_rounded
                                : Icons.downloading_rounded,
                            color: const Color(0xFF16A34A),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                heading,
                                style: TextStyle(
                                  color: c.ink,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                ),
                              ),
                              if (widget.title.trim().isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  widget.title.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: c.muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
