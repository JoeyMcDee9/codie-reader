import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db/app_database.dart';
import 'book_cover.dart';
import 'book_repository.dart';

enum _Filter { all, epub, pdf }

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  _Filter _filter = _Filter.all;
  bool _importing = false;

  Future<void> _import() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['epub', 'pdf'],
      );
      if (files.isEmpty) return;
      setState(() => _importing = true);
      final file = files.first;
      final bytes = await file.readAsBytes();
      final book = await ref.read(bookRepositoryProvider).importBook(fileName: file.name, bytes: bytes);
      messenger.showSnackBar(SnackBar(content: Text('Added “${book.title}”')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Import failed: $e')));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(coverBackfillProvider);
    final books = ref.watch(libraryProvider);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _importing ? null : _import,
        icon: _importing
            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.add),
        label: Text(_importing ? 'Adding…' : 'Add book'),
      ),
      body: books.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not load library: $e')),
        data: (list) {
          final continueBook = list.where((b) => b.lastOpenedAt != null && b.progress < 0.995).firstOrNull;
          final shown = switch (_filter) {
            _Filter.all => list,
            _Filter.epub => list.where((b) => b.format == BookFormat.epub).toList(),
            _Filter.pdf => list.where((b) => b.format == BookFormat.pdf).toList(),
          };
          return CustomScrollView(slivers: [
            SliverAppBar.large(
              title: const Text('Library'),
              actions: [
                IconButton(
                  tooltip: 'Settings',
                  icon: const Icon(Icons.tune_rounded),
                  onPressed: () => context.push('/settings'),
                ),
                const SizedBox(width: 4),
              ],
            ),
            if (list.isEmpty)
              SliverFillRemaining(hasScrollBody: false, child: _EmptyLibrary(onAdd: _import))
            else ...[
              if (continueBook != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  sliver: SliverToBoxAdapter(child: _ContinueCard(book: continueBook)),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                sliver: SliverToBoxAdapter(
                  child: Row(children: [
                    Text('Your books', style: Theme.of(context).textTheme.titleMedium),
                    const Spacer(),
                    for (final f in _Filter.values)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: ChoiceChip(
                          label: Text(switch (f) {
                            _Filter.all => 'All',
                            _Filter.epub => 'EPUB',
                            _Filter.pdf => 'PDF',
                          }),
                          selected: _filter == f,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setState(() => _filter = f),
                        ),
                      ),
                  ]),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 104),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 170,
                    childAspectRatio: 0.52,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 18,
                  ),
                  itemCount: shown.length,
                  itemBuilder: (_, i) => _BookTile(book: shown[i]),
                ),
              ),
            ],
          ]);
        },
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.book});
  final Book book;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final pct = (book.progress * 100).round();
    return Card(
      color: scheme.primaryContainer,
      child: InkWell(
        onTap: () => context.push('/reader/${book.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            SizedBox(width: 72, height: 108, child: BookCover(book: book, radius: 10, showTitle: false)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('CONTINUE READING',
                    style: t.labelSmall?.copyWith(color: scheme.onPrimaryContainer, letterSpacing: 1.2)),
                const SizedBox(height: 6),
                Text(book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.titleMedium?.copyWith(color: scheme.onPrimaryContainer)),
                if (book.author != null)
                  Text(book.author!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodySmall?.copyWith(color: scheme.onPrimaryContainer.withValues(alpha: 0.75))),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: LinearProgressIndicator(
                      value: book.progress,
                      minHeight: 6,
                      color: scheme.primary,
                      backgroundColor: scheme.onPrimaryContainer.withValues(alpha: 0.12),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text('$pct%', style: t.labelMedium?.copyWith(color: scheme.onPrimaryContainer)),
                ]),
              ]),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: 'Resume',
              onPressed: () => context.push('/reader/${book.id}'),
              icon: const Icon(Icons.play_arrow_rounded),
            ),
          ]),
        ),
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 96),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(
          width: 112,
          height: 112,
          decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
          child: Icon(Icons.auto_stories_rounded, size: 52, color: scheme.onPrimaryContainer),
        ),
        const SizedBox(height: 24),
        Text('Your shelf is empty', style: t.headlineSmall),
        const SizedBox(height: 8),
        Text('Add an EPUB or PDF and Codie will read along with you.',
            textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: 24),
        FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add), label: const Text('Add your first book')),
      ]),
    );
  }
}

class _BookTile extends ConsumerWidget {
  const _BookTile({required this.book});
  final Book book;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final isNew = book.lastOpenedAt == null;
    final finished = book.progress >= 0.995;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => context.push('/reader/${book.id}'),
      onLongPress: () => _showActions(context, ref),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Stack(fit: StackFit.expand, children: [
            BookCover(book: book),
            if (isNew || finished)
              Positioned(
                top: 8,
                right: 8,
                child: _Badge(
                  label: finished ? 'Done' : 'New',
                  icon: finished ? Icons.check_rounded : null,
                  color: finished ? scheme.tertiary : scheme.primary,
                  onColor: finished ? scheme.onTertiary : scheme.onPrimary,
                ),
              ),
            if (!isNew && !finished && book.progress > 0)
              Positioned(
                left: 8,
                right: 8,
                bottom: 8,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: book.progress,
                    minHeight: 4,
                    color: Colors.white,
                    backgroundColor: Colors.black38,
                  ),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 8),
        Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall),
        const SizedBox(height: 2),
        Text(
          isNew
              ? (book.author ?? book.format.name.toUpperCase())
              : '${(book.progress * 100).round()}% · ${book.author ?? book.format.name.toUpperCase()}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ]),
    );
  }

  Future<void> _showActions(BuildContext context, WidgetRef ref) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: SizedBox(width: 40, height: 60, child: BookCover(book: book, radius: 6, showTitle: false)),
              title: Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(book.author ?? book.format.name.toUpperCase()),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit title & author'),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
              title: Text('Remove from library', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ]),
        ),
      ),
    );
    if (!context.mounted) return;
    final repo = ref.read(bookRepositoryProvider);
    if (action == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Remove book?'),
          content: Text('“${book.title}” and Codie\'s memories of it will be removed from this phone.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
          ],
        ),
      );
      if (ok == true) await repo.delete(book);
    } else if (action == 'edit') {
      final title = TextEditingController(text: book.title);
      final author = TextEditingController(text: book.author ?? '');
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Book details'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Title')),
            const SizedBox(height: 12),
            TextField(controller: author, decoration: const InputDecoration(labelText: 'Author')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        ),
      );
      if (ok == true) {
        await repo.updateMetadata(book.id, title: title.text, author: author.text);
      }
    }
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color, required this.onColor, this.icon});
  final String label;
  final Color color;
  final Color onColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) Icon(icon, size: 12, color: onColor),
            if (icon != null) const SizedBox(width: 2),
            Text(label, style: TextStyle(color: onColor, fontSize: 11, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
}
