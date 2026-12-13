import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import 'epub_metadata.dart';

export 'epub_metadata.dart' show BookMetadata;

/// Reads EPUB metadata (OPF) and covers, and renders a PDF's first page as
/// its cover. Never throws: anything unreadable just yields empty metadata.
class BookMetadataReader {
  const BookMetadataReader();

  Future<BookMetadata> epub(String filePath) async {
    try {
      final bytes = await File(filePath).readAsBytes();
      return await Isolate.run(() => parseEpub(bytes));
    } catch (e) {
      debugPrint('EPUB metadata failed: $e');
      return const BookMetadata();
    }
  }

  Future<BookMetadata> pdf(String filePath, {double coverWidth = 480}) async {
    PdfDocument? doc;
    try {
      doc = await PdfDocument.openFile(filePath);
      if (doc.pages.isEmpty) return const BookMetadata();
      final page = doc.pages.first;
      final w = coverWidth;
      final h = coverWidth * page.height / page.width;
      final rendered = await page.render(
        fullWidth: w,
        fullHeight: h,
        width: w.round(),
        height: h.round(),
        backgroundColor: 0xFFFFFFFF,
      );
      if (rendered == null) return const BookMetadata();
      final ui.Image image;
      try {
        image = await rendered.createImage();
      } finally {
        rendered.dispose();
      }
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (png == null) return const BookMetadata();
      return BookMetadata(cover: png.buffer.asUint8List(), coverExtension: '.png');
    } catch (e) {
      debugPrint('PDF cover failed: $e');
      return const BookMetadata();
    } finally {
      await doc?.dispose();
    }
  }

  /// Pure parsing (see epub_metadata.dart). Runs inside an isolate.
  static BookMetadata parseEpub(Uint8List bytes) => parseEpubMetadata(bytes);
}
