import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

/// Title, author and cover pulled from a book file.
class BookMetadata {
  const BookMetadata({this.title, this.author, this.cover, this.coverExtension = '.jpg'});
  final String? title;
  final String? author;
  final Uint8List? cover;
  final String coverExtension;
}

/// Reads title, author and cover from an EPUB's OPF package. Pure Dart (no
/// Flutter), so it runs in an isolate and in plain-Dart tests. Throws on a
/// file that isn't a zip.
BookMetadata parseEpubMetadata(Uint8List bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? read(String name) {
    final f = zip.findFile(name);
    return f == null ? null : utf8.decode(f.content, allowMalformed: true);
  }

  final container = read('META-INF/container.xml');
  if (container == null) return const BookMetadata();
  final opfPath = XmlDocument.parse(container)
      .findAllElements('rootfile')
      .map((e) => e.getAttribute('full-path'))
      .firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null);
  if (opfPath == null) return const BookMetadata();
  final opfText = read(opfPath);
  if (opfText == null) return const BookMetadata();

  final opf = XmlDocument.parse(opfText);
  String? dc(String local) {
    for (final e in opf.descendants.whereType<XmlElement>()) {
      if (e.name.local == local) {
        final t = e.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (t.isNotEmpty) return t;
      }
    }
    return null;
  }

  final items = opf.descendants.whereType<XmlElement>().where((e) => e.name.local == 'item').toList();
  bool isImage(XmlElement e) => (e.getAttribute('media-type') ?? '').startsWith('image/');

  // EPUB 3: properties="cover-image"; EPUB 2: <meta name="cover" content="id">;
  // otherwise any image item whose id or file name mentions "cover".
  XmlElement? cover = items.where((e) => (e.getAttribute('properties') ?? '').contains('cover-image')).firstOrNull;
  if (cover == null) {
    final coverId = opf.descendants
        .whereType<XmlElement>()
        .where((e) => e.name.local == 'meta' && e.getAttribute('name') == 'cover')
        .map((e) => e.getAttribute('content'))
        .firstOrNull;
    if (coverId != null) cover = items.where((e) => e.getAttribute('id') == coverId).firstOrNull;
  }
  cover ??= items
      .where(
        (e) =>
            isImage(e) &&
            ((e.getAttribute('id') ?? '').toLowerCase().contains('cover') ||
                (e.getAttribute('href') ?? '').toLowerCase().contains('cover')),
      )
      .firstOrNull;

  Uint8List? coverBytes;
  var ext = '.jpg';
  final href = cover?.getAttribute('href');
  if (cover != null && href != null && isImage(cover)) {
    final path = p.posix.normalize(p.posix.join(p.posix.dirname(opfPath), Uri.decodeFull(href)));
    final f = zip.findFile(path);
    if (f != null) {
      coverBytes = f.content;
      final e = p.extension(path).toLowerCase();
      if (e.isNotEmpty) ext = e;
    }
  }
  return BookMetadata(title: dc('title'), author: dc('creator'), cover: coverBytes, coverExtension: ext);
}
