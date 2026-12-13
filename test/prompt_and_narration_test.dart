import 'package:codie_reader/core/network/base_url.dart';
import 'package:codie_reader/features/narration/sentence_splitter.dart';
import 'package:codie_reader/integrations/codie/codie_api.dart';
import 'package:codie_reader/integrations/codie/prompt_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PromptBuilder', () {
    const builder = PromptBuilder(maxRecentChars: 10, maxMemories: 2);
    const book = BookContext(
      title: 'Alice',
      author: 'Carroll',
      locationLabel: 'Page 3 of 10',
      recentText: '0123456789ABCDEF',
      memories: ['m1', 'm2', 'm3'],
    );

    test('selection request carries passage, question and trimmed context', () {
      final r = builder.askAboutSelection(selectedText: 'Down the rabbit hole', question: 'Why?', book: book);
      expect(r.intent, CompanionIntent.askAboutSelection);
      expect(r.selectedText, 'Down the rabbit hole');
      expect(r.message, contains('Why?'));
      expect(r.recentText, '6789ABCDEF');
      expect(r.memories, ['m2', 'm3']);
      expect((r.bookTitle, r.bookAuthor, r.locationLabel), ('Alice', 'Carroll', 'Page 3 of 10'));
    });

    test('selection without a question uses a default prompt', () {
      final r = builder.askAboutSelection(selectedText: 'x', book: book);
      expect(r.message, contains('What do you think'));
    });

    test('interjection asks for a brief in-character reaction', () {
      final r = builder.interjection(book: book);
      expect(r.intent, CompanionIntent.interjection);
      expect(r.message, contains('short'));
    });
  });

  group('splitSentences', () {
    test('splits and merges short sentences', () {
      final out = splitSentences('Hi. I am Codie. This is a much longer sentence that stands on its own!',
          minChars: 15);
      expect(out.first, 'Hi. I am Codie.');
      expect(out.last, endsWith('own!'));
    });

    test('breaks overly long runs', () {
      final long = List.filled(100, 'word').join(' ');
      final out = splitSentences(long, maxChars: 50);
      expect(out.every((s) => s.length <= 50), isTrue);
      expect(out.join(' ').split(' ').length, 100);
    });

    test('empty input', () => expect(splitSentences('   '), isEmpty));
  });

  test('normalizeBaseUrl', () {
    expect(normalizeBaseUrl('100.64.0.5:8000/'), 'http://100.64.0.5:8000');
    expect(normalizeBaseUrl('https://codie.tailnet.ts.net'), 'https://codie.tailnet.ts.net');
    expect(normalizeBaseUrl(''), '');
  });
}
