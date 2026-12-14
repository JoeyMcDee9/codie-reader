import 'dart:async';
import 'dart:io';

import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/db/app_database.dart';
import '../book_reader.dart';
import '../edge_tap.dart';

class EpubReaderView extends StatefulWidget {
  const EpubReaderView({
    super.key,
    required this.book,
    required this.callbacks,
    required this.onLocationsGenerated,
  });

  final Book book;
  final ReaderCallbacks callbacks;
  final ValueChanged<String> onLocationsGenerated;

  @override
  State<EpubReaderView> createState() => _EpubReaderViewState();
}

class _EpubReaderViewState extends State<EpubReaderView> implements BookReaderHandle {
  final _controller = EpubController();
  String? _selectedText;
  late final _edgeTap = EdgeTapDetector(
    onPrevious: () => _controller.prev(),
    onNext: () => _controller.next(),
    onBlockedTap: () {
      _selectedText = null;
      _controller.clearSelection();
    },
  );
  EpubLocation? _last;
  double _progress = 0;
  // ---- Load guard. epub.js measures the WebView once, when the book loads.
  // On a reopen the WebView is warm, so the book can load before Android has
  // sized the view: at height 0 nothing renders AND epub.js's internal queue
  // is left waiting forever (page turns then hang); at a stale height the book
  // is drawn off-centre. So: check that the load happened at the real size,
  // and if not, reload the book (cleanly) now that the size is known.
  Timer? _guard;
  int _reloads = 0;
  bool _scriptInstalled = false;

  /// Set once the book is on screen; the theme can only be applied after.
  bool _bookLoaded = false;
  bool _settled = false;
  ColorScheme? _appliedScheme;

  /// The viewer opens the saved position before it applies the font size;
  /// the text then re-flows and the view ends up a page early. Once loading
  /// has finished the layout is final, so going to the saved position again
  /// shows the page that was open when the book was closed.
  void _settleOnSavedPage() {
    // onEpubLoaded can fire again later; settle only on first open, or it
    // would pull the reader back here after every page turn.
    if (_settled) return;
    _settled = true;
    final saved = widget.book.lastLocation;
    if (saved == null || saved.isEmpty) return;
    Future.delayed(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      try {
        _controller.display(cfi: saved);
      } catch (_) {}
    });
  }

  /// Applies [readerTheme]. The viewer resets the theme to plain colours at
  /// the end of loading, dropping our CSS, so this runs after onEpubLoaded
  /// and again whenever the app's colours change.
  void _applyTheme(ColorScheme scheme) {
    if (!_bookLoaded || scheme == _appliedScheme) return;
    _appliedScheme = scheme;
    unawaited(_controller.updateTheme(theme: readerTheme(scheme)).catchError((_) {}));
  }
  bool _loadOk = false;
  int _ticks = 0;
  int _lastReloadTick = -100;

  /// Same file; a different path spelling makes the viewer see a new source
  /// and do a full, clean reload.
  EpubSource get _source {
    final path = widget.book.filePath;
    final cut = path.lastIndexOf('/') + 1;
    return EpubSource.fromFile(File('${path.substring(0, cut)}${'./' * _reloads}${path.substring(cut)}'));
  }

  @override
  void initState() {
    super.initState();
    _guard = Timer.periodic(const Duration(milliseconds: 250), (_) => _checkLoad());
  }

  @override
  void dispose() {
    _guard?.cancel();
    super.dispose();
  }

  Future<void> _checkLoad() async {
    final web = _controller.webViewController;
    if (web == null || !mounted) return;
    if (++_ticks > 160) {
      _guard?.cancel(); // ~40 s: give up quietly.
      return;
    }
    try {
      if (!_scriptInstalled) {
        final r = await web.callMethod('eval', [epubFitScript]);
        _scriptInstalled = r == 'installed' || r == 'ok';
        if (!_scriptInstalled) return;
      }
      final state = await web.callMethod('eval', ['window.__codieLoadState()']);
      if (!mounted) return;
      if (state == 'ok') {
        _loadOk = true;
        await web.callMethod('eval', ['window.__codieLoadOk = true']);
        _guard?.cancel();
      } else if (state == 'bad' && !_loadOk && _reloads < 2 && _ticks - _lastReloadTick >= 8) {
        // At most two reloads, ≥2 s apart, so a reload can finish first.
        // (Normally one is enough: see __codieLoadState in epubFitScript.)
        _lastReloadTick = _ticks;
        setState(() => _reloads++);
      }
    } catch (_) {
      // Page not ready yet; try again on the next tick.
    }
  }

  @override
  Future<String> currentPageText() async {
    try {
      final res = await _controller.extractCurrentPageText();
      return res.text ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  Future<bool> nextPage() async {
    if (_progress >= 0.999) return false;
    _controller.next();
    return true;
  }

  Future<void> _onRelocated(EpubLocation loc) async {
    final prev = _last;
    _last = loc;
    _progress = loc.progress;
    final chapterEnded = prev != null &&
        loc.chapterPage == 1 &&
        prev.chapterPage != null &&
        prev.chapterTotalPages != null &&
        prev.chapterPage! >= prev.chapterTotalPages!;
    final pct = (loc.progress * 100).round();
    final label = loc.chapterPage != null && loc.chapterTotalPages != null
        ? 'Chapter page ${loc.chapterPage}/${loc.chapterTotalPages} · $pct%'
        : '$pct% through the book';
    final position = ReaderPosition(
      // The page's end, not its start: the start position sits exactly on
      // the boundary with the previous page, and reopening the book there
      // shows the previous page. The end is always inside this page.
      location: loc.endCfi.isNotEmpty ? loc.endCfi : loc.startCfi,
      label: label,
      progress: loc.progress,
      chapterEnded: chapterEnded,
    );
    // Report the position right away so it's saved even if the reader is
    // closed while the page text is still being extracted; then the text.
    widget.callbacks.onPageShown(position, '');
    final text = await currentPageText();
    if (!mounted || text.trim().isEmpty) return;
    widget.callbacks.onPageShown(position, text);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_bookLoaded) WidgetsBinding.instance.addPostFrameCallback((_) => _applyTheme(scheme));
    return EpubViewer(
      epubController: _controller,
      epubSource: _source,
      initialCfi: widget.book.lastLocation,
      initialLocations: widget.book.epubLocations,
      displaySettings: EpubDisplaySettings(
        flow: EpubFlow.paginated,
        snap: true,
        fontSize: 18,
        theme: readerTheme(scheme),
      ),
      onEpubLoaded: () {
        _bookLoaded = true;
        _applyTheme(scheme);
        _settleOnSavedPage();
        widget.callbacks.onReady(this);
      },
      onLocationsGenerated: widget.onLocationsGenerated,
      onRelocated: _onRelocated,
      onTouchDown: _edgeTap.down,
      onTouchUp: (x, y) => _edgeTap.up(x, y, blocked: _selectedText != null),
      onTextSelected: (sel) => _selectedText = sel.selectedText,
      onDeselection: () => _selectedText = null,
      selectionContextMenu: EpubContextMenu(
        items: [
          EpubContextMenuItem(
            id: 27,
            title: 'Ask Codie',
            action: () {
              final text = _selectedText?.trim();
              if (text != null && text.isNotEmpty) {
                widget.callbacks.onAskAboutSelection(text);
                _controller.clearSelection();
              }
            },
          ),
        ],
      ),
      onLoadError: (error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open book: ${error.message}')),
        );
      },
    );
  }
}

/// Injected into the reader page (see the load guard above). Provides
/// `__codieLoadState()` ('wait' | 'ok' | 'bad': did the book load at the real
/// size?), re-fits epub.js on later size changes once the load is known good,
/// and corrects the chapter page number. Idempotent; returns 'installed'/'ok'.
const epubFitScript = '''
(function () {
  if (window.__codieFit) return 'ok';
  window.__codieFit = true;
  var payloadHooked = false, lastW = 0, lastH = 0;

  window.__codieLoadState = function () {
    var v = document.getElementById('viewer');
    var r = (typeof rendition !== 'undefined') ? rendition : null;
    var w = window.innerWidth, h = window.innerHeight;
    if (!v || !r || !w || !h) return 'wait';
    // loadBook() sets the viewer's style height to the height it measured,
    // as a bare number: the browser keeps it only when it is 0 ("0px"), and
    // then ignores every later (non-zero) value, so the viewer stays 0 px
    // tall for good: pages spill out visibly but touches miss them (no
    // swipes). Clear it so the stylesheet's 100% applies, and have the app
    // reload the book at the real size.
    if (v.style.height === '0px') {
      v.style.height = '';
      return 'bad';
    }
    return r.location ? 'ok' : 'wait';
  };

  // After a good load, follow later size changes (e.g. rotation).
  function fit() {
    hookPayload();
    if (!window.__codieLoadOk) return;
    var w = window.innerWidth, h = window.innerHeight;
    var v = document.getElementById('viewer');
    var r = (typeof rendition !== 'undefined') ? rendition : null;
    if (!w || !h || !v || !r) return;
    if (!lastW) { lastW = w; lastH = h; return; }
    if (w === lastW && h === lastH) return;
    lastW = w; lastH = h;
    try { r.resize(w, h); } catch (e) {}
  }

  // epub.js's own chapter page counter (location.start.displayed.page) is
  // wrong with the continuous manager. Work it out from how far the current
  // chapter is scrolled, and correct every report.
  function chapterPage(loc) {
    try {
      var m = rendition.manager, c = m.container, w = c.clientWidth;
      var views = (m.views && m.views._views) || [];
      var v = views.filter(function (x) { return x.section && x.section.index === loc.start.index; })[0];
      if (!v || !w) return null;
      var total = Math.max(1, Math.round(v.element.offsetWidth / w));
      var page = Math.round((c.scrollLeft - v.element.offsetLeft) / w) + 1;
      return [Math.min(Math.max(1, page), total), total];
    } catch (e) { return null; }
  }
  // The reader's own script may still be loading when this runs, so keep
  // trying until locationPayload exists.
  function hookPayload() {
    if (payloadHooked || typeof locationPayload !== 'function') return;
    payloadHooked = true;
    var origPayload = locationPayload;
    locationPayload = function (loc) {
      return origPayload(loc).then(function (p) {
        var cp = (p && p.chapterPage != null) ? chapterPage(loc) : null;
        if (cp) { p.chapterPage = cp[0]; p.chapterTotalPages = cp[1]; }
        return p;
      });
    };
  }

  window.addEventListener('resize', fit);
  // Platform-view size changes don't always fire 'resize'.
  setInterval(fit, 400);
  fit();
  return 'installed';
})()
''';

/// The book's colours, forced over the book's own stylesheet.
///
/// Many EPUBs (all of Project Gutenberg's, for one) set
/// `body { color: black; background-color: white }`. The viewer's built-in
/// dark theme only sets the text colour, so those books came out as white
/// text on a white page. Here the page is made transparent, so the reader's
/// background shows through, and every element uses the theme's text colour.
EpubTheme readerTheme(ColorScheme scheme) {
  String css(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  final text = css(scheme.onSurface);
  return EpubTheme.custom(
    backgroundDecoration: BoxDecoration(color: scheme.surface),
    foregroundColor: scheme.onSurface,
    customCss: {
      'html, body': {
        'background': 'transparent !important',
        'background-color': 'transparent !important',
        'color': '$text !important',
      },
      // Text in any element, except images and drawings, which keep theirs.
      'body *:not(img):not(svg)': {
        'color': 'inherit !important',
        'background-color': 'transparent !important',
      },
      'a, a *': {'color': '${css(scheme.primary)} !important'},
    },
  );
}
