import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';

/// YouTube-style top search & link analyzer bar with clipboard detection and Search History.
class UrlAnalyzerCard extends StatefulWidget {
  final String initialText;
  final bool isLoading;
  final String? errorText;
  final String? clipboardCandidate;
  final List<String> searchHistory;
  final ValueChanged<String> onAnalyze;
  final ValueChanged<String>? onRemoveHistoryItem;
  final VoidCallback? onClearHistory;
  final VoidCallback? onDismissClipboard;

  const UrlAnalyzerCard({
    super.key,
    required this.initialText,
    required this.isLoading,
    required this.onAnalyze,
    this.errorText,
    this.clipboardCandidate,
    this.searchHistory = const [],
    this.onRemoveHistoryItem,
    this.onClearHistory,
    this.onDismissClipboard,
  });

  @override
  State<UrlAnalyzerCard> createState() => _UrlAnalyzerCardState();
}

class _UrlAnalyzerCardState extends State<UrlAnalyzerCard> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  String _previousText = '';
  String _lastAutoTriggeredUrl = '';
  bool _showAllHistory = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _focusNode = FocusNode()..addListener(_handleFocusChange);
    _previousText = widget.initialText;
  }

  void _handleFocusChange() {
    if (mounted) {
      setState(() {});
    }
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
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _triggerAutoAnalyzeIfPastedUrl(String newValue) {
    final trimmed = newValue.trim();
    final delta = trimmed.length - _previousText.trim().length;
    _previousText = newValue;
    if (widget.isLoading || trimmed.isEmpty) return;
    if (delta >= 8 && Formatters.looksLikeSupportedUrl(trimmed)) {
      final extracted = Formatters.extractSupportedUrl(trimmed);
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
    final cleaned = Formatters.looksLikeSupportedUrl(text)
        ? Formatters.extractSupportedUrl(text)
        : text;
    _controller.text = cleaned;
    _previousText = cleaned;
    _controller.selection = TextSelection.collapsed(offset: cleaned.length);
    setState(() {});
    if (Formatters.looksLikeSupportedUrl(cleaned)) {
      _lastAutoTriggeredUrl = cleaned;
      widget.onAnalyze(cleaned);
    }
  }

  void _fillQueryWithoutSubmit(String q) {
    _controller.text = q;
    _previousText = q;
    _controller.selection = TextSelection.collapsed(offset: q.length);
    _focusNode.requestFocus();
    setState(() {});
  }

  void _submitQuery(String q) {
    _focusNode.unfocus();
    widget.onAnalyze(q);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final clipUrl = widget.clipboardCandidate;
    final queryFilter = _controller.text.trim().toLowerCase();

    final matchingHistory = widget.searchHistory.where((entry) {
      if (queryFilter.isEmpty) return true;
      return entry.toLowerCase().contains(queryFilter);
    }).toList();

    final shouldShowHistory = matchingHistory.isNotEmpty &&
        (_focusNode.hasFocus || _showAllHistory || queryFilter.isEmpty);
    final visibleHistory = _showAllHistory || _focusNode.hasFocus
        ? matchingHistory.take(8).toList()
        : matchingHistory.take(4).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (clipUrl != null && clipUrl.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: c.softSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.accent.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                Icon(Icons.link_rounded, size: 18, color: c.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: () {
                      _controller.text = clipUrl;
                      _submitQuery(clipUrl);
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Copied link ready',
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
                FilledButton(
                  onPressed: () {
                    _controller.text = clipUrl;
                    _submitQuery(clipUrl);
                  },
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  ),
                  child: const Text('Fetch', style: TextStyle(fontSize: 12)),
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
          const SizedBox(height: 10),
        ],

        // YouTube-style rounded Top Search Pill
        TextField(
          controller: _controller,
          focusNode: _focusNode,
          enabled: !widget.isLoading,
          textInputAction: TextInputAction.search,
          onSubmitted: _submitQuery,
          onChanged: (val) {
            setState(() {});
            _triggerAutoAnalyzeIfPastedUrl(val);
          },
          decoration: InputDecoration(
            hintText: 'Search YouTube or paste YT / IG / FB link...',
            prefixIcon: Icon(Icons.search_rounded, color: c.muted),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_controller.text.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear',
                    onPressed: widget.isLoading
                        ? null
                        : () {
                            _controller.clear();
                            _previousText = '';
                            _lastAutoTriggeredUrl = '';
                            setState(() {});
                          },
                    icon: Icon(Icons.close_rounded, size: 19, color: c.muted),
                  ),
                IconButton(
                  tooltip: 'Paste Link',
                  onPressed: widget.isLoading ? null : _pasteFromClipboard,
                  icon: Icon(Icons.content_paste_rounded, size: 19, color: c.ink),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 4,
              child: OutlinedButton.icon(
                onPressed: widget.isLoading ? null : _pasteFromClipboard,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                ),
                icon: const Icon(Icons.content_paste_rounded, size: 16),
                label: const Text(
                  'Paste Link',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 5,
              child: FilledButton.icon(
                onPressed: widget.isLoading
                    ? null
                    : () => _submitQuery(_controller.text),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                ),
                icon: widget.isLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.search_rounded, size: 17),
                label: Text(
                  widget.isLoading ? 'Loading...' : 'Search / Fetch',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),

        if (shouldShowHistory) ...[
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: c.softSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.cardBorder),
            ),
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.history_rounded, size: 15, color: c.muted),
                    const SizedBox(width: 6),
                    Text(
                      'Search History',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: c.muted,
                      ),
                    ),
                    const Spacer(),
                    if (matchingHistory.length > 4)
                      TextButton(
                        onPressed: () =>
                            setState(() => _showAllHistory = !_showAllHistory),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 26),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: Text(
                          _showAllHistory ? 'Less' : 'More',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                    if (widget.onClearHistory != null)
                      TextButton(
                        onPressed: widget.onClearHistory,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 26),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: Text(
                          'Clear all',
                          style: TextStyle(fontSize: 11.5, color: c.danger),
                        ),
                      ),
                  ],
                ),
                for (final item in visibleHistory)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      _controller.text = item;
                      _submitQuery(item);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          Icon(
                            Formatters.looksLikeSupportedUrl(item)
                                ? Icons.link_rounded
                                : Icons.history_rounded,
                            size: 16,
                            color: c.muted,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: c.ink,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Insert into search',
                            onPressed: () => _fillQueryWithoutSubmit(item),
                            icon: Icon(
                              Icons.north_west_rounded,
                              size: 15,
                              color: c.muted,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          if (widget.onRemoveHistoryItem != null)
                            IconButton(
                              tooltip: 'Remove from search history',
                              onPressed: () => widget.onRemoveHistoryItem!(item),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: c.muted,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],

        if (widget.errorText != null && widget.errorText!.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.danger.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: c.danger.withValues(alpha: 0.35)),
            ),
            child: Row(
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
          ),
        ],
      ],
    );
  }
}
