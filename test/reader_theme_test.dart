import 'package:codie_reader/features/reader/epub/epub_reader_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('reader theme overrides the book\'s own colours in dark mode', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark);
    final theme = readerTheme(scheme);
    final css = theme.customCss!;
    final body = css['html, body'] as Map;
    expect(body['background-color'], 'transparent !important');
    final hex = (scheme.onSurface.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
    expect(body['color'], '#$hex !important');
    expect((css['body *:not(img):not(svg)'] as Map)['color'], 'inherit !important');
    expect((theme.backgroundDecoration as BoxDecoration).color, scheme.surface);
  });
}
