/// Keeps a rolling window of what the reader has actually seen, keyed by
/// location so re-visiting a page doesn't duplicate text.
class ReadingContextTracker {
  ReadingContextTracker({this.maxPages = 8, this.maxChars = 6000});

  final int maxPages;
  final int maxChars;

  final List<_PageText> _pages = [];

  /// Text read since the last memory summarization.
  final StringBuffer _sinceSummary = StringBuffer();

  /// Records the text of a page that just became visible.
  /// Returns true if this was a page not already in the window.
  bool addPage(String location, String text) {
    final cleaned = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) return false;
    if (_pages.any((p) => p.location == location)) return false;

    _pages.add(_PageText(location, cleaned));
    while (_pages.length > maxPages) {
      _pages.removeAt(0);
    }
    _sinceSummary
      ..write(cleaned)
      ..write('\n');
    return true;
  }

  /// Most recent text, newest last, trimmed to [maxChars].
  String get recentText {
    final joined = _pages.map((p) => p.text).join('\n');
    return joined.length <= maxChars ? joined : joined.substring(joined.length - maxChars);
  }

  String get textSinceSummary => _sinceSummary.toString();

  void markSummarized() => _sinceSummary.clear();

  int get pageCount => _pages.length;

  void clear() {
    _pages.clear();
    _sinceSummary.clear();
  }
}

class _PageText {
  _PageText(this.location, this.text);
  final String location;
  final String text;
}
