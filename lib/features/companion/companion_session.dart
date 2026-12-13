import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_settings.dart';
import '../../core/db/app_database.dart';
import '../../integrations/codie/codie_api.dart';
import '../../integrations/codie/codie_providers.dart';
import '../../integrations/codie/prompt_builder.dart';
import '../interjection/interjection_engine.dart';
import '../interjection/memory_repository.dart';
import '../interjection/reading_context_tracker.dart';
import '../library/book_repository.dart';
import '../narration/sentence_splitter.dart';
import '../narration/speech_service.dart';
import '../narration/voice_player.dart';
import '../reader/book_reader.dart';

enum MessageKind { chat, selection, interjection }

class CompanionMessage {
  CompanionMessage({
    required this.fromUser,
    required this.text,
    this.kind = MessageKind.chat,
    this.pending = false,
    this.voice = const [],
    int? id,
  }) : id = id ?? _nextId++;

  static int _nextId = 1;

  final int id;
  final bool fromUser;
  final String text;
  final MessageKind kind;
  final bool pending;

  /// Codie's real voice for this reply, kept in memory for replay.
  final List<VoiceSegment> voice;

  CompanionMessage copyWith({String? text, bool? pending, List<VoiceSegment>? voice}) => CompanionMessage(
        id: id,
        fromUser: fromUser,
        text: text ?? this.text,
        kind: kind,
        pending: pending ?? this.pending,
        voice: voice ?? this.voice,
      );
}

/// Result of one streamed reply.
class _Reply {
  _Reply(this.text, this.voice, this.voiceUnavailable);
  final String text;
  final List<VoiceSegment> voice;
  final String? voiceUnavailable;
}

class CompanionState {
  const CompanionState({
    this.messages = const [],
    this.thinking = false,
    this.error,
    this.position,
    this.narrating = false,
  });

  final List<CompanionMessage> messages;

  final bool thinking;
  final String? error;
  final ReaderPosition? position;
  final bool narrating;

  CompanionState copyWith({
    List<CompanionMessage>? messages,
    bool? thinking,
    String? Function()? error,
    ReaderPosition? position,
    bool? narrating,
  }) =>
      CompanionState(
        messages: messages ?? this.messages,
        thinking: thinking ?? this.thinking,
        error: error != null ? error() : this.error,
        position: position ?? this.position,
        narrating: narrating ?? this.narrating,
      );
}

/// What the developer tools show about the interjection machinery.
class DevSnapshot {
  const DevSnapshot({
    required this.engine,
    required this.trackedPages,
    required this.recentChars,
    required this.unsummarizedChars,
    this.lastVoiceProblem,
  });
  final InterjectionStats engine;

  /// Why the last spoken reply fell back to the phone's TTS, if it did.
  final String? lastVoiceProblem;
  final int trackedPages;
  final int recentChars;
  final int unsummarizedChars;
}

/// Per-book orchestrator: receives reader events, keeps reading context,
/// triggers interjections/memories, and runs chat + narration.
class CompanionSession extends Notifier<CompanionState> {
  CompanionSession(this.bookId);

  final String bookId;

  final tracker = ReadingContextTracker();
  late InterjectionEngine _engine;
  BookReaderHandle? _reader;
  Book? _book;
  Timer? _saveDebounce;

  /// Position waiting for the debounced save; flushed on dispose.
  ReaderPosition? _pendingSave;
  int _narrationToken = 0;

  CodieApi get _api => ref.read(codieApiProvider);
  PromptBuilder get _prompts => ref.read(promptBuilderProvider);
  MemoryRepository get _memories => ref.read(memoryRepositoryProvider);

  @override
  CompanionState build() {
    _engine = InterjectionEngine(frequency: ref.read(settingsProvider).interjectionFrequency);
    ref.listen(settingsProvider.select((s) => s.interjectionFrequency), (_, f) {
      _engine.frequency = f;
    });
    // Capture now: ref can't be used inside onDispose.
    final speech = ref.read(speechServiceProvider);
    final voice = ref.read(voicePlayerProvider);
    final books = ref.read(bookRepositoryProvider);
    ref.onDispose(() {
      _saveDebounce?.cancel();
      // Leaving the reader right after a page turn must still save that page.
      final pending = _pendingSave;
      if (pending != null) {
        unawaited(books.saveProgress(bookId, location: pending.location, progress: pending.progress));
      }
      _narrationToken++;
      unawaited(speech.stop());
      unawaited(voice.stop());
    });
    unawaited(_loadBook());
    return const CompanionState();
  }

  Future<void> _loadBook() async {
    _book = await ref.read(bookRepositoryProvider).byId(bookId);
    await ref.read(bookRepositoryProvider).markOpened(bookId);
  }

  void attachReader(BookReaderHandle reader) => _reader = reader;

  bool get quiet => _engine.quiet;
  set quiet(bool v) => _engine.quiet = v;

  Future<BookContext> _context() async => BookContext(
        title: _book?.title,
        author: _book?.author,
        locationLabel: state.position?.label,
        recentText: tracker.recentText,
        memories: await _memories.recent(bookId),
      );

  // ---------------------------------------------------------------- reading

  void onPageShown(ReaderPosition pos, String text) {
    state = state.copyWith(position: pos);
    _pendingSave = pos;
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 600), () {
      _pendingSave = null;
      ref.read(bookRepositoryProvider).saveProgress(bookId, location: pos.location, progress: pos.progress);
    });

    final isNew = tracker.addPage(pos.location, text);
    if (!isNew) return;
    final decision = _engine.onNewPage(chapterEnded: pos.chapterEnded);
    if (decision.summarizeMemories) unawaited(_summarizeMemories());
    if (decision.interject && !state.narrating) unawaited(_interject());
  }

  // -------------------------------------------------- developer tools

  /// Counters and buffers behind interjections, for the developer tools.
  DevSnapshot devSnapshot() => DevSnapshot(
        engine: _engine.stats,
        trackedPages: tracker.pageCount,
        recentChars: tracker.recentText.length,
        unsummarizedChars: tracker.textSinceSummary.trim().length,
        lastVoiceProblem: _lastVoiceProblem,
      );

  String? _lastVoiceProblem;

  /// Developer tool: interject now, bypassing the page/time rules.
  /// Returns an error message, or null on success.
  Future<String?> interjectNow() async {
    if (_engine.busy) return 'Codie is already interjecting.';
    return _interject(reportErrors: true);
  }

  Future<String?> _interject({bool reportErrors = false}) async {
    _engine.begin();
    var delivered = false;
    CompanionMessage? placeholder; // added once text starts arriving
    try {
      final speakIt = ref.read(settingsProvider).speakInterjections;
      final req = _prompts.interjection(book: await _context());
      final reply = await _runReply(req, voice: speakIt, onText: (t) {
        if (t.trim().isEmpty) return;
        delivered = true;
        final p = placeholder;
        if (p == null) {
          placeholder = CompanionMessage(fromUser: false, text: t.trim(), kind: MessageKind.interjection, pending: true);
          _addMessage(placeholder!);
        } else {
          _updateMessage(p.id, (m) => m.copyWith(text: t.trim()));
        }
      });
      final p = placeholder;
      if (reply.text.isEmpty) {
        if (p != null) _removeMessage(p.id);
        return reportErrors ? 'Codie returned an empty reply.' : null;
      }
      delivered = true;
      if (p == null) {
        _addMessage(CompanionMessage(
          fromUser: false,
          text: reply.text,
          kind: MessageKind.interjection,
          voice: reply.voice,
        ));
      } else {
        _updateMessage(p.id, (m) => m.copyWith(text: reply.text, pending: false, voice: reply.voice));
      }
      return null;
    } catch (e) {
      final p = placeholder;
      if (p != null) _updateMessage(p.id, (m) => m.copyWith(pending: false));
      // Interjections are optional flavor; normally fail silently.
      if (!reportErrors) return null;
      return e is CodieApiException ? e.message : 'Interjection failed: $e';
    } finally {
      _engine.complete(delivered: delivered);
    }
  }

  /// Developer tool: save memories from the text read so far, now.
  /// Returns a status message.
  Future<String> summarizeNow() async {
    final chars = tracker.textSinceSummary.trim().length;
    if (chars < _minSummaryChars) {
      return 'Not enough new text yet ($chars of $_minSummaryChars characters). Read a page or two more.';
    }
    try {
      final saved = await _summarizeMemories(rethrowErrors: true);
      return saved == 0 ? 'Codie found nothing notable to remember yet.' : 'Saved $saved new memor${saved == 1 ? 'y' : 'ies'}.';
    } catch (e) {
      return e is CodieApiException ? e.message : 'Summary failed: $e';
    }
  }

  static const _minSummaryChars = 200;

  /// Returns how many memories were saved.
  Future<int> _summarizeMemories({bool rethrowErrors = false}) async {
    final since = tracker.textSinceSummary;
    if (since.trim().length < _minSummaryChars) return 0;
    try {
      final ctx = await _context();
      final req = _prompts.summarizeMemories(
        book: BookContext(
          title: ctx.title,
          author: ctx.author,
          locationLabel: ctx.locationLabel,
          recentText: since,
          memories: ctx.memories,
        ),
      );
      final raw = await _api.chatStream(req).join();
      final lines = parseMemoryLines(raw);
      if (lines.isNotEmpty) {
        await _memories.addAll(bookId, lines, location: state.position?.label);
      }
      tracker.markSummarized();
      return lines.length;
    } catch (_) {
      // Retry naturally at the next summarize point.
      if (rethrowErrors) rethrow;
      return 0;
    }
  }

  // ------------------------------------------------------------------- chat

  Future<void> sendChat(String text) async {
    if (text.trim().isEmpty) return;
    final history = _history();
    _addMessage(CompanionMessage(fromUser: true, text: text.trim()));
    final req = _prompts.chat(message: text.trim(), book: await _context(), history: history);
    await _streamReply(req, MessageKind.chat);
  }

  Future<void> askAboutSelection(String selectedText, {String? question}) async {
    final history = _history();
    _addMessage(CompanionMessage(
      fromUser: true,
      text: '“$selectedText”${question == null || question.isEmpty ? '' : '\n$question'}',
      kind: MessageKind.selection,
    ));
    final req = _prompts.askAboutSelection(
      selectedText: selectedText,
      question: question,
      book: await _context(),
      history: history,
    );
    await _streamReply(req, MessageKind.selection);
  }

  List<ChatTurn> _history() => state.messages
      .where((m) => !m.pending && m.kind != MessageKind.interjection)
      .map((m) => ChatTurn(fromUser: m.fromUser, text: m.text))
      .toList();

  Future<void> _streamReply(CompanionRequest req, MessageKind kind) async {
    final speakReplies = ref.read(settingsProvider).speakReplies;
    state = state.copyWith(thinking: true, error: () => null);
    final placeholder = CompanionMessage(fromUser: false, text: '', kind: kind, pending: true);
    _addMessage(placeholder);
    try {
      final reply = await _runReply(req, voice: speakReplies, onText: (t) {
        _updateMessage(placeholder.id, (m) => m.copyWith(text: t));
      });
      _updateMessage(placeholder.id, (m) => m.copyWith(text: reply.text, pending: false, voice: reply.voice));
      if (reply.voiceUnavailable != null) state = state.copyWith(error: () => reply.voiceUnavailable);
    } catch (e) {
      final msg = e is CodieApiException ? e.message : 'Something went wrong: $e';
      _updateMessage(placeholder.id, (m) => m.copyWith(text: msg, pending: false));
      state = state.copyWith(error: () => msg);
    } finally {
      state = state.copyWith(thinking: false);
    }
  }

  /// Streams a reply. With [voice], Codie's real voice (streamed from
  /// CODE27 to the phone) plays as it arrives. If the real voice isn't
  /// available (mock, or the stream failed), the phone's TTS reads the text.
  Future<_Reply> _runReply(
    CompanionRequest req, {
    required bool voice,
    required void Function(String textSoFar) onText,
  }) async {
    final player = ref.read(voicePlayerProvider);
    final buffer = StringBuffer();
    final segments = <VoiceSegment>[];
    String? unavailable;
    if (voice) await player.stop(); // a new reply supersedes the old one
    await for (final event in _api.converse(req, voice: voice)) {
      switch (event) {
        case ReplyText(:final delta):
          buffer.write(delta);
          onText(buffer.toString());
        case ReplyAudio(:final segment):
          segments.add(segment);
          player.enqueue(segment);
        case ReplyVoiceUnavailable(:final reason):
          unavailable = reason;
      }
    }
    final text = buffer.toString().trim();
    if (voice && segments.isEmpty && text.isNotEmpty) {
      final now = DateTime.now();
      final at = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      _lastVoiceProblem = '$at · ${unavailable ?? 'no audio arrived from CODE27'}';
      unawaited(ref.read(speechServiceProvider).speak(text));
    } else if (voice && segments.isNotEmpty) {
      _lastVoiceProblem = null;
    }
    return _Reply(text, segments, unavailable);
  }

  void _addMessage(CompanionMessage m) => state = state.copyWith(messages: [...state.messages, m]);

  void _removeMessage(int id) =>
      state = state.copyWith(messages: [for (final m in state.messages) if (m.id != id) m]);

  void _updateMessage(int id, CompanionMessage Function(CompanionMessage) change) => state = state.copyWith(
        messages: [for (final m in state.messages) m.id == id ? change(m) : m],
      );

  /// Replays a message: Codie's real voice if we have it, else phone TTS.
  Future<void> replay(CompanionMessage m) async {
    await ref.read(speechServiceProvider).stop();
    if (m.voice.isNotEmpty) {
      await ref.read(voicePlayerProvider).playAll(m.voice);
    } else {
      await ref.read(voicePlayerProvider).stop();
      await ref.read(speechServiceProvider).speak(m.text);
    }
  }

  Future<void> stopSpeaking() async {
    await ref.read(voicePlayerProvider).stop();
    await ref.read(speechServiceProvider).stop();
  }

  // -------------------------------------------------------------- narration

  /// Reads the current page aloud, then turns pages until stopped.
  Future<void> startNarration() async {
    final reader = _reader;
    if (reader == null || state.narrating) return;
    final token = ++_narrationToken;
    final speech = ref.read(speechServiceProvider);
    await ref.read(voicePlayerProvider).stop(); // don't talk over the book
    state = state.copyWith(narrating: true);
    try {
      while (token == _narrationToken) {
        final text = await reader.currentPageText();
        for (final sentence in splitSentences(text)) {
          if (token != _narrationToken) return;
          await speech.speak(sentence);
        }
        if (token != _narrationToken) return;
        final advanced = await reader.nextPage();
        if (!advanced) break;
        // Give the renderer a moment to lay out the new page.
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    } finally {
      if (token == _narrationToken) {
        state = state.copyWith(narrating: false);
      }
    }
  }

  Future<void> stopNarration() async {
    _narrationToken++;
    state = state.copyWith(narrating: false);
    await ref.read(speechServiceProvider).stop();
  }
}

final companionSessionProvider =
    NotifierProvider.autoDispose.family<CompanionSession, CompanionState, String>(CompanionSession.new);
