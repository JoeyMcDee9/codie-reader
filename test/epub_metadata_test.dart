import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:codie_reader/features/library/epub_metadata.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _zip(Map<String, List<int>> files) {
  final a = Archive();
  files.forEach((name, bytes) => a.addFile(ArchiveFile(name, bytes.length, bytes)));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

List<int> _s(String s) => utf8.encode(s);

const _container = '''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/pkg/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''';

void main() {
  final png = [0x89, 0x50, 0x4E, 0x47, 1, 2, 3];

  test('EPUB 3: cover-image property, relative href, UTF-8 title', () {
    final opf = '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>  Kōdī's   Story </dc:title><dc:creator>Ann Author</dc:creator>
  </metadata>
  <manifest>
    <item id="a" href="../text/ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="img" href="../images/my%20cover.png" media-type="image/png" properties="cover-image"/>
  </manifest>
</package>''';
    final m = parseEpubMetadata(_zip({
      'META-INF/container.xml': _s(_container),
      'OEBPS/pkg/content.opf': _s(opf),
      'OEBPS/images/my cover.png': png,
    }));
    expect(m.title, "Kōdī's Story");
    expect(m.author, 'Ann Author');
    expect(m.cover, png);
    expect(m.coverExtension, '.png');
  });

  test('EPUB 2: <meta name="cover"> points at the manifest item', () {
    final opf = '''<package xmlns="http://www.idpf.org/2007/opf" version="2.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Old</dc:title><meta name="cover" content="c1"/></metadata>
  <manifest><item id="c1" href="../c.jpg" media-type="image/jpeg"/></manifest>
</package>''';
    final m = parseEpubMetadata(_zip({
      'META-INF/container.xml': _s(_container),
      'OEBPS/pkg/content.opf': _s(opf),
      'OEBPS/c.jpg': [1, 2],
    }));
    expect(m.title, 'Old');
    expect(m.author, isNull);
    expect(m.cover, [1, 2]);
    expect(m.coverExtension, '.jpg');
  });

  test('no cover and no container yield empty fields, not errors', () {
    final noCover = parseEpubMetadata(_zip({
      'META-INF/container.xml': _s(_container),
      'OEBPS/pkg/content.opf': _s('<package><metadata/><manifest/></package>'),
    }));
    expect(noCover.cover, isNull);
    expect(noCover.title, isNull);
    expect(parseEpubMetadata(_zip({'mimetype': _s('application/epub+zip')})).title, isNull);
  });
}
