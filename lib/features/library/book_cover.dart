import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/db/app_database.dart';

/// A book's cover: the real one when extracted, otherwise a generated
/// gradient cover (colours derived from the title, so each book is distinct
/// but stable).
class BookCover extends StatelessWidget {
  const BookCover({super.key, required this.book, this.radius = 14, this.showTitle = true});

  final Book book;
  final double radius;

  /// Draw the title on generated covers (off for tiny thumbnails).
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final path = book.coverPath;
    final generated = _GeneratedCover(book: book, showTitle: showTitle);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 12, offset: const Offset(0, 4)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: path == null || path.isEmpty
            ? generated
            : Image.file(
                File(path),
                fit: BoxFit.cover,
                cacheWidth: 480,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => generated,
              ),
      ),
    );
  }
}

class _GeneratedCover extends StatelessWidget {
  const _GeneratedCover({required this.book, required this.showTitle});
  final Book book;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final hue = (book.title.hashCode % 360).abs().toDouble();
    final top = HSLColor.fromAHSL(1, hue, 0.45, 0.52).toColor();
    final bottom = HSLColor.fromAHSL(1, (hue + 35) % 360, 0.55, 0.30).toColor();
    final t = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [top, bottom]),
      ),
      child: Stack(children: [
        // Spine shading for a bit of depth.
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 6,
          child: ColoredBox(color: Colors.black.withValues(alpha: 0.15)),
        ),
        if (showTitle)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(book.format == BookFormat.pdf ? Icons.picture_as_pdf_outlined : Icons.auto_stories_outlined,
                  size: 18, color: Colors.white70),
              const Spacer(),
              Text(
                book.title,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: t.titleMedium?.copyWith(color: Colors.white, height: 1.15, fontWeight: FontWeight.w700),
              ),
              if (book.author != null) ...[
                const SizedBox(height: 4),
                Text(book.author!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.labelSmall?.copyWith(color: Colors.white70)),
              ],
            ]),
          ),
      ]),
    );
  }
}
