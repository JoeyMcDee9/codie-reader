import 'package:codie_reader/core/db/app_database.dart';
import 'package:codie_reader/features/interjection/memory_repository.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('books, progress and memories round-trip; cascade on delete', () async {
    await db.into(db.books).insert(BooksCompanion.insert(
          id: 'b1',
          title: 'Alice',
          format: BookFormat.epub,
          filePath: '/tmp/a.epub',
        ));
    await (db.update(db.books)..where((b) => b.id.equals('b1')))
        .write(const BooksCompanion(lastLocation: Value('epubcfi(/6/4)'), progress: Value(0.25)));

    final book = await (db.select(db.books)..where((b) => b.id.equals('b1'))).getSingle();
    expect(book.progress, 0.25);
    expect(book.format, BookFormat.epub);

    final memories = MemoryRepository(db);
    await memories.addAll('b1', ['first', 'second'], location: 'Page 1');
    expect(await memories.recent('b1'), containsAll(['first', 'second']));

    await (db.delete(db.books)..where((b) => b.id.equals('b1'))).go();
    expect(await memories.recent('b1'), isEmpty);
  });
}
