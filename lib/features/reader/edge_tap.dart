/// Turns quick taps near the left/right edge of a reader into page turns.
///
/// Feed it touch-down and touch-up positions normalized to the reader's size
/// (0..1 in both axes). Only a short tap that barely moved counts, so swipes,
/// long-press text selection and scrolling are unaffected. Format-agnostic:
/// EPUB feeds it the WebView's touch callbacks, PDF a Flutter [Listener].
class EdgeTapDetector {
  EdgeTapDetector({required this.onPrevious, required this.onNext, this.onBlockedTap});

  final void Function() onPrevious;
  final void Function() onNext;

  /// A tap anywhere while [up]'s `blocked` was true (text selected): used to
  /// clear the selection, which otherwise sticks and blocks page turns.
  final void Function()? onBlockedTap;

  /// Width of each edge zone, as a fraction of the reader's width.
  static const edgeFraction = 0.25;
  static const _maxTap = Duration(milliseconds: 350);

  /// Max movement between down and up, as a fraction of the reader size.
  static const _maxMove = 0.03;

  double? _downX, _downY;
  DateTime? _downAt;
  DateTime? _lastFired;

  void down(double x, double y) {
    _downX = x;
    _downY = y;
    _downAt = DateTime.now();
  }

  /// Forget the current touch (e.g. a second finger joined: it's a pinch).
  void cancel() => _downAt = null;

  /// [blocked]: true while text is selected, so a tap just clears the
  /// selection instead of also turning the page.
  void up(double x, double y, {bool blocked = false}) {
    final at = _downAt, dx = _downX, dy = _downY;
    _downAt = null;
    if (at == null || dx == null || dy == null) return;
    final now = DateTime.now();
    if (now.difference(at) > _maxTap) return;
    if ((x - dx).abs() > _maxMove || (y - dy).abs() > _maxMove) return;
    if (blocked) {
      onBlockedTap?.call();
      return;
    }
    // Some WebViews report the same touch twice; one tap, one turn.
    final last = _lastFired;
    if (last != null && now.difference(last) < const Duration(milliseconds: 250)) return;
    if (x < edgeFraction) {
      _lastFired = now;
      onPrevious();
    } else if (x > 1 - edgeFraction) {
      _lastFired = now;
      onNext();
    }
  }
}
