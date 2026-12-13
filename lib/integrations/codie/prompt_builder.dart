import 'codie_api.dart';

/// Builds [CompanionRequest]s for each intent. Kept separate (and pure) so
/// prompting can be tuned and unit-tested independently of transport.
class PromptBuilder {
  const PromptBuilder({this.maxRecentChars = 4000, this.maxMemories = 8});

  final int maxRecentChars;
  final int maxMemories;

  CompanionRequest chat({
    required String message,
    required BookContext book,
    List<ChatTurn> history = const [],
  }) =>
      _base(CompanionIntent.chat, message, book, history: history);

  CompanionRequest askAboutSelection({
    required String selectedText,
    required BookContext book,
    String? question,
    List<ChatTurn> history = const [],
  }) {
    final q = (question == null || question.trim().isEmpty)
        ? 'What do you think about this passage?'
        : question.trim();
    return _base(
      CompanionIntent.askAboutSelection,
      'I highlighted this passage: "$selectedText"\n\n$q',
      book,
      selectedText: selectedText,
      history: history,
    );
  }

  CompanionRequest interjection({required BookContext book}) => _base(
        CompanionIntent.interjection,
        'You are reading along with me. In one or two short, casual, '
        'in-character sentences, react to what we just read. You may call back '
        'to a memory if it fits naturally. Do not summarize.',
        book,
      );

  CompanionRequest summarizeMemories({required BookContext book}) => _base(
        CompanionIntent.summarizeMemories,
        'List up to 3 notable moments from the recent text worth remembering '
        'for later conversation, one per line, each under 20 words. No preamble.',
        book,
      );

  CompanionRequest _base(
    CompanionIntent intent,
    String message,
    BookContext book, {
    String? selectedText,
    List<ChatTurn> history = const [],
  }) {
    final recent = book.recentText;
    return CompanionRequest(
      intent: intent,
      message: message,
      bookTitle: book.title,
      bookAuthor: book.author,
      locationLabel: book.locationLabel,
      selectedText: selectedText,
      recentText: recent == null || recent.length <= maxRecentChars
          ? recent
          : recent.substring(recent.length - maxRecentChars),
      memories: book.memories.length <= maxMemories
          ? book.memories
          : book.memories.sublist(book.memories.length - maxMemories),
      history: history.length <= 12 ? history : history.sublist(history.length - 12),
    );
  }
}

/// Snapshot of the reading state passed into prompt building.
class BookContext {
  const BookContext({
    this.title,
    this.author,
    this.locationLabel,
    this.recentText,
    this.memories = const [],
  });

  final String? title;
  final String? author;
  final String? locationLabel;
  final String? recentText;
  final List<String> memories;
}
