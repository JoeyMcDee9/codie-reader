import 'package:codie_reader/core/config/app_settings.dart';
import 'package:codie_reader/features/interjection/interjection_engine.dart';
import 'package:codie_reader/features/interjection/memory_repository.dart';
import 'package:codie_reader/features/interjection/reading_context_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('InterjectionEngine', () {
    late DateTime now;
    InterjectionEngine engine(InterjectionFrequency f) =>
        InterjectionEngine(frequency: f, clock: () => now, warmupPages: 2);

    setUp(() => now = DateTime(2026, 1, 1, 12));

    test('waits for page count and time gap', () {
      final e = engine(InterjectionFrequency.chatty); // 3 pages, 2 min
      now = now.add(const Duration(minutes: 5));
      expect(e.onNewPage().interject, isFalse); // warmup 1
      expect(e.onNewPage().interject, isFalse); // warmup 2
      expect(e.onNewPage().interject, isTrue); // page 3, gap ok
    });

    test('respects minimum gap after an interjection', () {
      final e = engine(InterjectionFrequency.chatty);
      now = now.add(const Duration(minutes: 5));
      for (var i = 0; i < 3; i++) {
        e.onNewPage();
      }
      e.begin();
      e.complete();
      for (var i = 0; i < 5; i++) {
        expect(e.onNewPage().interject, isFalse, reason: 'gap not elapsed');
      }
      now = now.add(const Duration(minutes: 3));
      expect(e.onNewPage().interject, isTrue);
    });

    test('does not overlap while busy, and quiet/off suppress', () {
      final e = engine(InterjectionFrequency.chatty);
      now = now.add(const Duration(minutes: 5));
      e.onNewPage();
      e.onNewPage();
      e.begin();
      expect(e.onNewPage().interject, isFalse);
      e.complete(delivered: false);
      e.quiet = true;
      expect(e.onNewPage().interject, isFalse);
      e.quiet = false;
      e.frequency = InterjectionFrequency.off;
      expect(e.onNewPage().interject, isFalse);
    });

    test('chapter end triggers interjection early and memory summary', () {
      final e = engine(InterjectionFrequency.rare); // 12 pages
      now = now.add(const Duration(minutes: 30));
      e.onNewPage();
      e.onNewPage();
      final d = e.onNewPage(chapterEnded: true);
      expect(d.interject, isTrue);
      expect(d.summarizeMemories, isTrue);
    });
  });

  group('ReadingContextTracker', () {
    test('dedupes locations and keeps a rolling window', () {
      final t = ReadingContextTracker(maxPages: 2);
      expect(t.addPage('a', 'one'), isTrue);
      expect(t.addPage('a', 'one again'), isFalse);
      t.addPage('b', 'two');
      t.addPage('c', 'three');
      expect(t.recentText, 'two\nthree');
      expect(t.textSinceSummary, contains('one'));
      t.markSummarized();
      expect(t.textSinceSummary, isEmpty);
    });

    test('ignores empty pages and trims to maxChars', () {
      final t = ReadingContextTracker(maxChars: 5);
      expect(t.addPage('x', '   '), isFalse);
      t.addPage('y', 'abcdefghij');
      expect(t.recentText, 'fghij');
    });
  });

  test('parseMemoryLines strips bullets and caps at 3', () {
    expect(
      parseMemoryLines('- Alice met the Hatter\n2) The tea party\n\n• A riddle\n* extra'),
      ['Alice met the Hatter', 'The tea party', 'A riddle'],
    );
    expect(parseMemoryLines('Nothing notable yet.'), isEmpty);
  });

  group('stats (developer tools)', () {
    test('counts down to the triggering page and the time gap', () {
      var now = DateTime(2026, 1, 1, 12);
      final e = InterjectionEngine(frequency: InterjectionFrequency.chatty, clock: () => now);
      expect(e.stats.warmupPagesLeft, 2);
      expect(e.stats.pagesToGo, 3);
      expect(e.stats.nextInterjection, startsWith('On new page 3 from here, once 2m 0s'));
      e.onNewPage();
      e.onNewPage();
      now = now.add(const Duration(minutes: 3));
      expect(e.stats.warmupPagesLeft, 0);
      expect(e.stats.nextInterjection, 'On the next new page');
      expect(e.onNewPage().interject, isTrue);
    });

    test('reports quiet mode and off', () {
      final e = InterjectionEngine(frequency: InterjectionFrequency.normal)..quiet = true;
      expect(e.stats.nextInterjection, contains('quiet mode'));
      e.frequency = InterjectionFrequency.off;
      expect(e.stats.nextInterjection, contains('off'));
    });
  });
}
