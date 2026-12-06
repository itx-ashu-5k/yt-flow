import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';

/// Shared URL & YouTube search bar with auto-fetch on paste and In-App Sniffer Browser launcher.
class UrlAnalyzerCard extends StatefulWidget {
  final String initialText;
  final bool isLoading;
  final String? errorText;
  final String? clipboardCandidate;
  final ValueChanged<String> onAnalyze;
  final VoidCallback? onDismissClipboard;
  final VoidCallback? onOpenBrowser;

  const UrlAnalyzerCard({
    super.key,
    required this.initialText,
    required this.isLoading,
    required this.onAnalyze,
    this.errorText,
    this.clipboardCandidate,
    this.onDismissClipboard,
    this.onOpenBrowser,
  });

  @override
  State<UrlAnalyzerCard> createState() => _UrlAnalyzerCardState();
}

class _UrlAnalyzerCardState extends State<UrlAnalyzerCard> {
  late final TextEditingController _controller;
  String _previousText = '';
  String _lastAutoTriggeredUrl = '';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _previousText = widget.initialText;
  }

  @override
  void didUpdateWidget(covariant UrlAnalyzerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialText != oldWidget.initialText &&
        widget.initialText != _controller.text) {
      _controller.text = widget.initialText;
      _previousText = widget.initialText;
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _triggerAutoAnalyzeIfPastedUrl(String newValue) {
    final trimmed = newValue.trim();
    final delta = trimmed.length - _previousText.trim().length;
    _previousText = newValue;
    if (widget.isLoading || trimmed.isEmpty) return;
    if (delta >= 8 && Formatters.looksLikeAnyUrl(trimmed)) {
      final extracted = Formatters.extractAnyUrl(trimmed);
      if (extracted.isNotEmpty && extracted != _lastAutoTriggeredUrl) {
        _lastAutoTriggeredUrl = extracted;
        widget.onAnalyze(extracted);
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Clipboard is empty')),
      );
      return;
    }
    final isUrl = Formatters.looksLikeAnyUrl(text);
    final cleaned = isUrl ? Formatters.extractAnyUrl(text) : text;
    _controller.text = cleaned;
    _previousText = cleaned;
    _controller.selection = TextSelection.collapsed(offset: cleaned.length);
    setState(() {});
    if (isUrl) {
      _lastAutoTriggeredUrl = cleaned;
      widget.onAnalyze(cleaned);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final clipUrl = widget.clipboardCandidate;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (clipUrl != null && clipUrl.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: c.softSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.cardBorder),
                ),
                child: Row(
                  children: [
                    Icon(Icons.content_paste_go_rounded, size: 18, color: c.ink),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          _controller.text = clipUrl;
                          widget.onAnalyze(clipUrl);
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Link detected in clipboard',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: c.ink,
                              ),
                            ),
                            Text(
                              clipUrl,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, color: c.muted),
                            ),
                          ],
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        _controller.text = clipUrl;
                        widget.onAnalyze(clipUrl);
                      },
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('Analyze'),
                    ),
                    if (widget.onDismissClipboard != null)
                      IconButton(
                        onPressed: widget.onDismissClipboard,
                        icon: Icon(Icons.close_rounded, size: 17, color: c.muted),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _controller,
              enabled: !widget.isLoading,
              textInputAction: TextInputAction.search,
              onSubmitted: widget.onAnalyze,
              onChanged: (val) {
                setState(() {});
                _triggerAutoAnalyzeIfPastedUrl(val);
              },
              decoration: InputDecoration(
                hintText: 'Paste any website link or search YouTube...',
                prefixIcon: Icon(Icons.link_rounded, color: c.muted),
                suffixIcon: _controller.text.isNotEmpty
                    ? IconButton(
                        onPressed: widget.isLoading
                            ? null
                            : () {
                                _controller.clear();
                                _previousText = '';
                                _lastAutoTriggeredUrl = '';
                                setState(() {});
                              },
                        icon: Icon(Icons.close_rounded, color: c.muted),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 4,
                  child: OutlinedButton.icon(
                    onPressed: widget.isLoading ? null : _pasteFromClipboard,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                    ),
                    icon: const Icon(Icons.content_paste_rounded, size: 17),
                    label: const Text(
                      'Paste',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 5,
                  child: FilledButton.icon(
                    onPressed: widget.isLoading
                        ? null
                        : () => widget.onAnalyze(_controller.text),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                    ),
                    icon: widget.isLoading
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          )
                        : const Icon(Icons.auto_awesome_rounded, size: 17),
                    label: Text(
                      widget.isLoading ? 'Fetching...' : 'Analyze',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (widget.onOpenBrowser != null) ...[
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: 'Open In-App Sniffer Browser',
                    onPressed: widget.onOpenBrowser,
                    icon: const Icon(Icons.public_rounded, size: 20),
                  ),
                ],
              ],
            ),
            if (widget.errorText != null && widget.errorText!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.danger.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.error_outline_rounded, size: 18, color: c.danger),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.errorText!,
                            style: TextStyle(fontSize: 12.5, color: c.danger),
                          ),
                        ),
                      ],
                    ),
                    if (widget.onOpenBrowser != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: widget.onOpenBrowser,
                          icon: const Icon(Icons.public_rounded, size: 16),
                          label: const Text('Open in Sniffer Browser'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
