import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../providers/analyzer_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/search_history_provider.dart';

/// NewPipe-style dedicated full-screen search & link input view with visible
/// Search History, fill-into-box arrows (↖), per-item delete, and 1-tap paste.
class NewPipeSearchScreen extends ConsumerStatefulWidget {
  final String initialQuery;

  const NewPipeSearchScreen({super.key, this.initialQuery = ''});

  @override
  ConsumerState<NewPipeSearchScreen> createState() => _NewPipeSearchScreenState();
}

class _NewPipeSearchScreenState extends ConsumerState<NewPipeSearchScreen> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty || !mounted) return;
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      setState(() {});
      _submit(text);
    } catch (_) {}
  }

  void _submit(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    ref.read(navigationTabProvider.notifier).selectTab(0);
    ref.read(analyzerProvider.notifier).analyze(trimmed);
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ytColors;
    final history = ref.watch(searchHistoryProvider);
    final analyzer = ref.watch(analyzerProvider);
    final filterText = _controller.text.trim().toLowerCase();
    final filteredHistory = filterText.isEmpty
        ? history
        : history.where((h) => h.toLowerCase().contains(filterText)).toList();

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          focusNode: _focusNode,
          textInputAction: TextInputAction.search,
          style: TextStyle(
            color: c.headerFg,
            fontSize: 16.5,
            fontWeight: FontWeight.w500,
          ),
          cursorColor: c.headerFg,
          decoration: InputDecoration(
            hintText: 'Search YouTube or paste link...',
            hintStyle: TextStyle(
              color: c.headerFg.withValues(alpha: 0.62),
              fontSize: 16,
            ),
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: _submit,
        ),
        actions: [
          IconButton(
            tooltip: 'Paste Link',
            onPressed: _pasteFromClipboard,
            icon: const Icon(Icons.content_paste_rounded),
          ),
          if (_controller.text.isNotEmpty)
            IconButton(
              tooltip: 'Clear input',
              onPressed: () {
                _controller.clear();
                setState(() {});
                _focusNode.requestFocus();
              },
              icon: const Icon(Icons.close_rounded),
            ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (val) {
              if (val == 'clear_all') {
                ref.read(searchHistoryProvider.notifier).clearAll();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'clear_all',
                child: Text('Clear search history'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (analyzer.clipboardCandidate != null &&
              analyzer.clipboardCandidate!.isNotEmpty)
            Material(
              color: c.accent.withValues(alpha: 0.12),
              child: ListTile(
                dense: true,
                leading: Icon(Icons.link_rounded, color: c.accent),
                title: const Text(
                  'Copied link detected — tap to analyze',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  analyzer.clipboardCandidate!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5),
                ),
                trailing: IconButton(
                  tooltip: 'Dismiss',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => ref
                      .read(analyzerProvider.notifier)
                      .dismissClipboardCandidate(),
                ),
                onTap: () => _submit(analyzer.clipboardCandidate!),
              ),
            ),
          if (filteredHistory.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.search_rounded,
                        size: 48,
                        color: c.muted.withValues(alpha: 0.55),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _controller.text.trim().isEmpty
                            ? 'Search YouTube or paste any YouTube, Instagram, or Facebook link'
                            : 'Tap Enter / Search on keyboard for "${_controller.text.trim()}"',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: c.muted, fontSize: 13.5),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                itemCount: filteredHistory.length,
                itemBuilder: (context, idx) {
                  final entry = filteredHistory[idx];
                  return Dismissible(
                    key: ValueKey('hist_$entry'),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: c.danger,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 18),
                      child: const Icon(Icons.delete_outline, color: Colors.white),
                    ),
                    onDismissed: (_) =>
                        ref.read(searchHistoryProvider.notifier).removeEntry(entry),
                    child: ListTile(
                      leading: Icon(Icons.history_rounded, color: c.muted),
                      title: Text(
                        entry,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: c.ink,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Remove from history',
                            onPressed: () => ref
                                .read(searchHistoryProvider.notifier)
                                .removeEntry(entry),
                            icon: Icon(Icons.close_rounded, size: 18, color: c.muted),
                          ),
                          IconButton(
                            tooltip: 'Fill into search bar',
                            onPressed: () {
                              _controller.value = TextEditingValue(
                                text: entry,
                                selection: TextSelection.collapsed(
                                  offset: entry.length,
                                ),
                              );
                              setState(() {});
                            },
                            icon: Icon(
                              Icons.north_west_rounded,
                              size: 20,
                              color: c.muted,
                            ),
                          ),
                        ],
                      ),
                      onTap: () => _submit(entry),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
