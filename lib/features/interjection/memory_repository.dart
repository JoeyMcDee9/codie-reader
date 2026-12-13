import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';

/// Per-book long-term memories the companion can reference later.
class MemoryRepository {
  MemoryRepository(this._db);
  final AppDatabase _db;

  Future<List<String>> recent(String bookId, {int limit = 8}) async {
    final rows = await (_db.select(_db.memories)
          ..where((m) => m.bookId.equals(bookId))
          ..orderBy([(m) => OrderingTerm.desc(m.createdAt)])
          ..limit(limit))
        .get();
    return rows.reversed.map((r) => r.body).toList();
  }

  Stream<List<Memory>> watch(String bookId) => (_db.select(_db.memories)
        ..where((m) => m.bookId.equals(bookId))
        ..orderBy([(m) => OrderingTerm.desc(m.createdAt)]))
      .watch();

  Future<void> addAll(String bookId, Iterable<String> bodies, {String? location}) async {
    await _db.batch((b) {
      b.insertAll(
        _db.memories,
        bodies.map((body) => MemoriesCompanion.insert(
              bookId: bookId,
              body: body,
              location: Value(location),
            )),
      );
    });
  }

  Future<void> delete(int id) => (_db.delete(_db.memories)..where((m) => m.id.equals(id))).go();
}

/// Turns a model's "one per line" answer into clean memory entries.
List<String> parseMemoryLines(String raw) => raw
    .split('\n')
    .map((l) => l.replaceFirst(RegExp(r'^\s*([-*•]|\d+[.)])\s*'), '').trim())
    .where((l) => l.isNotEmpty && l.toLowerCase() != 'nothing notable yet.')
    .take(3)
    .toList();

final memoryRepositoryProvider =
    Provider<MemoryRepository>((ref) => MemoryRepository(ref.watch(appDatabaseProvider)));
