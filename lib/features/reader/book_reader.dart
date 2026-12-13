/// Format-agnostic contract every reader view (EPUB, PDF, future CBZ/TXT…)
/// implements, so companion features never depend on a specific renderer.
abstract interface class BookReaderHandle {
  /// Plain text currently on screen.
  Future<String> currentPageText();

  /// Advance one page. Returns false at end of book.
  Future<bool> nextPage();
}

/// Emitted by reader views whenever a new page is shown.
class ReaderPosition {
  const ReaderPosition({
    required this.location,
    required this.label,
    required this.progress,
    this.chapterEnded = false,
  });

  /// Stable, format-specific location (EPUB CFI or PDF page number).
  final String location;

  /// Human readable, e.g. "Page 12 of 340" or "Chapter 4 · 35%".
  final String label;

  /// 0..1 through the whole book.
  final double progress;

  /// True when this page change crossed a chapter boundary.
  final bool chapterEnded;
}

/// Callbacks reader views use to talk to the shell.
class ReaderCallbacks {
  const ReaderCallbacks({
    required this.onReady,
    required this.onPageShown,
    required this.onAskAboutSelection,
  });

  final void Function(BookReaderHandle handle) onReady;
  final void Function(ReaderPosition position, String pageText) onPageShown;
  final void Function(String selectedText) onAskAboutSelection;
}
