import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_settings.dart';
import '../../core/db/app_database.dart';
import '../companion/chat_sheet.dart';
import '../companion/companion_dock.dart';
import '../companion/companion_session.dart';
import '../dev/dev_tools_sheet.dart';
import '../library/book_repository.dart';
import 'book_reader.dart';
import 'epub/epub_reader_view.dart';
import 'pdf/pdf_reader_view.dart';

/// Hosts a format-specific reader plus the companion overlay and controls.
class ReaderScreen extends ConsumerWidget {
  const ReaderScreen({super.key, required this.bookId});
  final String bookId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = ref.watch(bookByIdProvider(bookId));
    return book.when(
      loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(appBar: AppBar(), body: Center(child: Text('$e'))),
      data: (b) => b == null
          ? Scaffold(appBar: AppBar(), body: const Center(child: Text('Book not found')))
          : _ReaderBody(book: b),
    );
  }
}

class _ReaderBody extends ConsumerStatefulWidget {
  const _ReaderBody({required this.book});
  final Book book;

  @override
  ConsumerState<_ReaderBody> createState() => _ReaderBodyState();
}

class _ReaderBodyState extends ConsumerState<_ReaderBody> {
  bool _quiet = false;

  CompanionSession get _session => ref.read(companionSessionProvider(widget.book.id).notifier);

  late final ReaderCallbacks _callbacks = ReaderCallbacks(
    onReady: (handle) => _session.attachReader(handle),
    onPageShown: (pos, text) => _session.onPageShown(pos, text),
    onAskAboutSelection: _askAboutSelection,
  );

  Future<void> _askAboutSelection(String text) async {
    final question = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ask Codie'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('“${text.length > 200 ? '${text.substring(0, 200)}…' : text}”',
              style: const TextStyle(fontStyle: FontStyle.italic)),
          const SizedBox(height: 12),
          TextField(
            controller: question,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Optional question (e.g. "What does this mean?")'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ask')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    _session.askAboutSelection(text, question: question.text);
    await ChatSheet.show(context, widget.book.id);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(companionSessionProvider(widget.book.id));
    final book = widget.book;

    final reader = switch (book.format) {
      BookFormat.epub => EpubReaderView(
          book: book,
          callbacks: _callbacks,
          onLocationsGenerated: (l) => ref.read(bookRepositoryProvider).saveEpubLocations(book.id, l),
        ),
      BookFormat.pdf => PdfReaderView(book: book, callbacks: _callbacks),
    };

    final devMode = ref.watch(settingsProvider.select((s) => s.devMode));
    final scheme = Theme.of(context).colorScheme;
    final progress = state.position?.progress ?? book.progress;

    return Scaffold(
      // Don't shrink the reader when the keyboard opens (chat, Ask Codie):
      // resizing the EPUB WebView makes epub.js re-lay out the book.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
          if (state.position != null)
            Text(state.position!.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
        ]),
        actions: [
          if (devMode)
            IconButton(
              tooltip: 'Developer tools',
              icon: Icon(Icons.developer_mode_rounded, color: scheme.tertiary),
              onPressed: () => DevToolsSheet.show(context, book.id),
            ),
          IconButton(
            tooltip: state.narrating ? 'Stop reading aloud' : 'Read aloud',
            isSelected: state.narrating,
            icon: const Icon(Icons.headphones_outlined),
            selectedIcon: const Icon(Icons.stop_circle_rounded),
            onPressed: () => state.narrating ? _session.stopNarration() : _session.startNarration(),
          ),
          IconButton(
            tooltip: 'Chat with Codie',
            icon: const Icon(Icons.chat_bubble_outline_rounded),
            onPressed: () => ChatSheet.show(context, book.id),
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) {
              if (v == 'quiet') {
                setState(() {
                  _quiet = !_quiet;
                  _session.quiet = _quiet;
                });
              } else if (v == 'dev') {
                DevToolsSheet.show(context, book.id);
              }
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: 'quiet',
                checked: _quiet,
                child: const Text('Quiet mode'),
              ),
              if (devMode)
                const PopupMenuItem(
                  value: 'dev',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.developer_mode_rounded),
                    title: Text('Developer tools'),
                  ),
                ),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(3),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 3,
            borderRadius: BorderRadius.zero,
            backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
          ),
        ),
      ),
      // The book on top, Codie's dock below it. The dock has a fixed height,
      // so the book never has to re-lay out when Codie speaks.
      body: Column(children: [
        Expanded(child: SafeArea(top: false, bottom: false, child: reader)),
        CompanionDock(
          bookId: book.id,
          quiet: _quiet,
          onOpenChat: () => ChatSheet.show(context, book.id),
        ),
      ]),
    );
  }
}
