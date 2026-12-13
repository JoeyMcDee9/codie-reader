import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import 'book_metadata.dart';

class BookRepository {
  BookRepository(this._db, [this._metadata = const BookMetadataReader()]);

  final AppDatabase _db;
  final BookMetadataReader _metadata;
  static const _uuid = Uuid();

  Stream<List<Book>> watchAll() => (_db.select(_db.books)
        ..orderBy([
          (b) => OrderingTerm(expression: b.lastOpenedAt, mode: OrderingMode.desc, nulls: NullsOrder.last),
          (b) => OrderingTerm(expression: b.addedAt, mode: OrderingMode.desc),
        ]))
      .watch();

  Future<Book?> byId(String id) =>
      (_db.select(_db.books)..where((b) => b.id.equals(id))).getSingleOrNull();

  /// Copies the picked file into app storage and registers it.
  Future<Book> importBook({required String fileName, required Uint8List bytes}) async {
    final ext = p.extension(fileName).toLowerCase();
    final format = switch (ext) {
      '.epub' => BookFormat.epub,
      '.pdf' => BookFormat.pdf,
      _ => throw UnsupportedError('Unsupported file type: $ext'),
    };
    final id = _uuid.v4();
    final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'books'));
    await dir.create(recursive: true);
    final dest = File(p.join(dir.path, '$id$ext'));
    await dest.writeAsBytes(bytes, flush: true);

    final entry = BooksCompanion.insert(
      id: id,
      title: _titleFromFileName(fileName),
      format: format,
      filePath: dest.path,
    );
    await _db.into(_db.books).insert(entry);
    final book = (await byId(id))!;
    await _applyMetadata(book, useTitle: true);
    return (await byId(id))!;
  }

  /// Extracts covers for books imported before covers existed (or whose
  /// extraction hasn't run yet). Safe to call repeatedly.
  Future<void> backfillCovers() async {
    final pending = await (_db.select(_db.books)..where((b) => b.coverPath.isNull())).get();
    for (final book in pending) {
      await _applyMetadata(book, useTitle: false);
    }
  }

  Future<void> _applyMetadata(Book book, {required bool useTitle}) async {
    final meta = switch (book.format) {
      BookFormat.epub => await _metadata.epub(book.filePath),
      BookFormat.pdf => await _metadata.pdf(book.filePath),
    };
    var coverPath = '';
    if (meta.cover != null && meta.cover!.isNotEmpty) {
      try {
        final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'covers'));
        await dir.create(recursive: true);
        final f = File(p.join(dir.path, '${book.id}${meta.coverExtension}'));
        await f.writeAsBytes(meta.cover!, flush: true);
        coverPath = f.path;
      } catch (_) {}
    }
    await (_db.update(_db.books)..where((b) => b.id.equals(book.id))).write(BooksCompanion(
      coverPath: Value(coverPath),
      // Only take the embedded title/author on first import, so user edits stick.
      title: useTitle && meta.title != null ? Value(meta.title!) : const Value.absent(),
      author: useTitle && meta.author != null && book.author == null ? Value(meta.author) : const Value.absent(),
    ));
  }

  Future<void> updateMetadata(String id, {String? title, String? author}) =>
      (_db.update(_db.books)..where((b) => b.id.equals(id))).write(BooksCompanion(
        title: title == null || title.trim().isEmpty ? const Value.absent() : Value(title.trim()),
        author: author == null || author.trim().isEmpty ? const Value.absent() : Value(author.trim()),
      ));

  Future<void> saveProgress(String id, {required String location, required double progress}) =>
      (_db.update(_db.books)..where((b) => b.id.equals(id))).write(BooksCompanion(
        lastLocation: Value(location),
        progress: Value(progress.clamp(0, 1).toDouble()),
        lastOpenedAt: Value(DateTime.now()),
      ));

  Future<void> saveEpubLocations(String id, String locations) =>
      (_db.update(_db.books)..where((b) => b.id.equals(id)))
          .write(BooksCompanion(epubLocations: Value(locations)));

  Future<void> markOpened(String id) => (_db.update(_db.books)..where((b) => b.id.equals(id)))
      .write(BooksCompanion(lastOpenedAt: Value(DateTime.now())));

  Future<void> delete(Book book) async {
    await (_db.delete(_db.books)..where((b) => b.id.equals(book.id))).go();
    for (final path in [book.filePath, book.coverPath]) {
      if (path == null || path.isEmpty) continue;
      final f = File(path);
      if (await f.exists()) await f.delete();
    }
  }

  static String _titleFromFileName(String name) {
    final base = p.basenameWithoutExtension(name).replaceAll(RegExp(r'[_\-]+'), ' ').trim();
    return base.isEmpty ? 'Untitled' : base;
  }
}

final bookRepositoryProvider =
    Provider<BookRepository>((ref) => BookRepository(ref.watch(appDatabaseProvider)));

final libraryProvider = StreamProvider<List<Book>>((ref) => ref.watch(bookRepositoryProvider).watchAll());

/// Runs once per app start: extracts missing covers in the background.
final coverBackfillProvider = FutureProvider<void>((ref) => ref.watch(bookRepositoryProvider).backfillCovers());

/// autoDispose so every time a book is opened its *current* saved position
/// is read from the database (a cached copy would reopen at a stale page and
/// then overwrite the real progress with it).
final bookByIdProvider = FutureProvider.autoDispose.family<Book?, String>(
  (ref, id) => ref.watch(bookRepositoryProvider).byId(id),
);
