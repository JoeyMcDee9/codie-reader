import '../../core/config/app_settings.dart';

typedef Clock = DateTime Function();

/// Decides *when* the companion should casually chime in. Pure logic with an
/// injectable clock so it is fully unit-testable.
class InterjectionEngine {
  InterjectionEngine({
    required this.frequency,
    Clock? clock,
    this.summarizeEveryPages = 15,
    this.warmupPages = 2,
  }) : _clock = clock ?? DateTime.now {
    _lastInterjection = _clock();
  }

  InterjectionFrequency frequency;
  final Clock _clock;

  /// Pages read before a memory summarization is suggested.
  final int summarizeEveryPages;

  /// Don't interject in the first few pages after opening a book.
  final int warmupPages;

  late DateTime _lastInterjection;
  int _pagesSinceInterjection = 0;
  int _pagesSinceSummary = 0;
  int _pagesThisSession = 0;
  bool _busy = false;
  bool quiet = false;

  /// Call on every *new* page seen. Returns what (if anything) to do now.
  InterjectionDecision onNewPage({bool chapterEnded = false}) {
    _pagesThisSession++;
    _pagesSinceInterjection++;
    _pagesSinceSummary++;

    final summarize = _pagesSinceSummary >= summarizeEveryPages || chapterEnded;
    if (summarize) _pagesSinceSummary = 0;

    return InterjectionDecision(
      interject: _shouldInterject(chapterEnded: chapterEnded),
      summarizeMemories: summarize,
    );
  }

  bool _shouldInterject({required bool chapterEnded}) {
    if (quiet || _busy || frequency == InterjectionFrequency.off) return false;
    if (_pagesThisSession <= warmupPages) return false;
    final gapOk = _clock().difference(_lastInterjection) >= frequency.minGap;
    if (!gapOk) return false;
    return chapterEnded || _pagesSinceInterjection >= frequency.pages;
  }

  /// Whether an interjection request is in flight.
  bool get busy => _busy;

  /// Snapshot of the counters, for the developer tools.
  InterjectionStats get stats => InterjectionStats(
        frequency: frequency,
        pagesSinceInterjection: _pagesSinceInterjection,
        sinceLastInterjection: _clock().difference(_lastInterjection),
        warmupPagesLeft: (warmupPages - _pagesThisSession).clamp(0, warmupPages),
        pagesSinceSummary: _pagesSinceSummary,
        summarizeEveryPages: summarizeEveryPages,
        busy: _busy,
        quiet: quiet,
      );

  /// Mark that an interjection request started (prevents overlap).
  void begin() => _busy = true;

  /// Mark that the interjection finished (successfully or not).
  void complete({bool delivered = true}) {
    _busy = false;
    if (delivered) {
      _lastInterjection = _clock();
      _pagesSinceInterjection = 0;
    }
  }
}

class InterjectionStats {
  const InterjectionStats({
    required this.frequency,
    required this.pagesSinceInterjection,
    required this.sinceLastInterjection,
    required this.warmupPagesLeft,
    required this.pagesSinceSummary,
    required this.summarizeEveryPages,
    required this.busy,
    required this.quiet,
  });

  final InterjectionFrequency frequency;
  final int pagesSinceInterjection;
  final Duration sinceLastInterjection;

  /// Upcoming new pages that can't trigger one yet (start-of-session warm-up).
  final int warmupPagesLeft;
  final int pagesSinceSummary;
  final int summarizeEveryPages;
  final bool busy;
  final bool quiet;

  /// New pages to turn until the page that triggers (1 = the next one).
  int get pagesToGo => (frequency.pages - pagesSinceInterjection).clamp(1, 1 << 30);
  Duration get timeLeft {
    final left = frequency.minGap - sinceLastInterjection;
    return left.isNegative ? Duration.zero : left;
  }

  /// When the next automatic interjection will happen, in words.
  String get nextInterjection {
    if (frequency == InterjectionFrequency.off) return 'Never: interjections are off';
    if (quiet) return 'Never: quiet mode is on';
    if (busy) return 'One is in progress';
    final pages = pagesToGo <= 1 && warmupPagesLeft == 0
        ? 'the next new page'
        : 'new page ${pagesToGo > warmupPagesLeft ? pagesToGo : warmupPagesLeft + 1} from here';
    final m = timeLeft.inMinutes, sec = timeLeft.inSeconds % 60;
    return timeLeft > Duration.zero
        ? 'On $pages, once ${m}m ${sec}s have passed'
        : 'On $pages${warmupPagesLeft == 0 && pagesToGo > 1 ? ' (or a chapter end)' : ''}';
  }
}

class InterjectionDecision {
  const InterjectionDecision({required this.interject, required this.summarizeMemories});
  final bool interject;
  final bool summarizeMemories;

  static const none = InterjectionDecision(interject: false, summarizeMemories: false);
}
