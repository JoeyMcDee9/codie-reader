import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../core/db/app_database.dart';
import '../book_reader.dart';
import '../edge_tap.dart';

class PdfReaderView extends StatefulWidget {
  const PdfReaderView({super.key, required this.book, required this.callbacks});

  final Book book;
  final ReaderCallbacks callbacks;

  @override
  State<PdfReaderView> createState() => _PdfReaderViewState();
}

class _PdfReaderViewState extends State<PdfReaderView> implements BookReaderHandle {
  final _controller = PdfViewerController();
  PdfDocument? _document;
  int _page = 1;
  int _pointers = 0;
  late final _edgeTap = EdgeTapDetector(onPrevious: () => _goTo(_page - 1), onNext: () => _goTo(_page + 1));

  void _goTo(int page) {
    final doc = _document;
    if (doc == null || page < 1 || page > doc.pages.length) return;
    _controller.goToPage(pageNumber: page);
  }

  Offset _normalized(Offset local) {
    final size = context.size;
    if (size == null || size.isEmpty) return Offset.zero;
    return Offset(local.dx / size.width, local.dy / size.height);
  }

  int get _initialPage => int.tryParse(widget.book.lastLocation ?? '') ?? 1;

  Future<String> _pageText(int pageNumber) async {
    final doc = _document;
    if (doc == null || pageNumber < 1 || pageNumber > doc.pages.length) return '';
    try {
      return await doc.pages[pageNumber - 1].loadSearchText(ensureLoaded: true) ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  Future<String> currentPageText() => _pageText(_page);

  @override
  Future<bool> nextPage() async {
    final doc = _document;
    if (doc == null || _page >= doc.pages.length) return false;
    await _controller.goToPage(pageNumber: _page + 1);
    return true;
  }

  Future<void> _onPageChanged(int? page) async {
    if (page == null || _document == null) return;
    _page = page;
    final total = _document!.pages.length;
    final position = ReaderPosition(
      location: '$page',
      label: 'Page $page of $total',
      progress: total <= 1 ? 1 : (page - 1) / (total - 1),
    );
    // Position first (saved immediately), page text once extracted.
    widget.callbacks.onPageShown(position, '');
    final text = await _pageText(page);
    if (!mounted || text.trim().isEmpty) return;
    widget.callbacks.onPageShown(position, text);
  }

  @override
  Widget build(BuildContext context) {
    // A Listener only observes touches, so the viewer's own scrolling,
    // zooming and text selection keep working unchanged.
    return Listener(
      onPointerDown: (e) {
        _pointers++;
        if (_pointers == 1) {
          final p = _normalized(e.localPosition);
          _edgeTap.down(p.dx, p.dy);
        } else {
          _edgeTap.cancel(); // pinch zoom
        }
      },
      onPointerUp: (e) {
        _pointers = (_pointers - 1).clamp(0, 10);
        final p = _normalized(e.localPosition);
        _edgeTap.up(p.dx, p.dy);
      },
      onPointerCancel: (_) {
        _pointers = (_pointers - 1).clamp(0, 10);
        _edgeTap.cancel();
      },
      child: _viewer(),
    );
  }

  Widget _viewer() {
    return PdfViewer.file(
      widget.book.filePath,
      controller: _controller,
      initialPageNumber: _initialPage,
      params: PdfViewerParams(
        onViewerReady: (document, controller) {
          _document = document;
          widget.callbacks.onReady(this);
          // Report the saved page, not controller.pageNumber: it can still be
          // 1 before the viewer has jumped there, which would overwrite progress.
          _onPageChanged(_initialPage);
        },
        onPageChanged: _onPageChanged,
        customizeContextMenuItems: (params, items) {
          items.insert(
            0,
            ContextMenuButtonItem(
              label: 'Ask Codie',
              onPressed: () async {
                final text = (await params.textSelectionDelegate.getSelectedText()).trim();
                params.dismissContextMenu();
                if (text.isNotEmpty) widget.callbacks.onAskAboutSelection(text);
              },
            ),
          );
        },
      ),
    );
  }
}
