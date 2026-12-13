/// Splits prose into speakable chunks (sentences), merging very short ones
/// and breaking very long ones so TTS requests stay small and responsive.
List<String> splitSentences(String text, {int minChars = 40, int maxChars = 300}) {
  final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.isEmpty) return const [];

  final raw = RegExp(r'[^.!?…]+(?:[.!?…]+["”’)\]]*|$)')
      .allMatches(normalized)
      .map((m) => m.group(0)!.trim())
      .where((s) => s.isNotEmpty);

  final out = <String>[];
  var buffer = '';
  for (final s in raw) {
    buffer = buffer.isEmpty ? s : '$buffer $s';
    if (buffer.length >= minChars) {
      out.addAll(_breakLong(buffer, maxChars));
      buffer = '';
    }
  }
  if (buffer.isNotEmpty) {
    if (out.isNotEmpty && buffer.length < minChars && out.last.length + buffer.length < maxChars) {
      out[out.length - 1] = '${out.last} $buffer';
    } else {
      out.addAll(_breakLong(buffer, maxChars));
    }
  }
  return out;
}

Iterable<String> _breakLong(String s, int maxChars) sync* {
  var rest = s;
  while (rest.length > maxChars) {
    var cut = rest.lastIndexOf(RegExp(r'[,;:] '), maxChars);
    if (cut <= 0) cut = rest.lastIndexOf(' ', maxChars);
    if (cut <= 0) cut = maxChars;
    yield rest.substring(0, cut + 1).trim();
    rest = rest.substring(cut + 1).trim();
  }
  if (rest.isNotEmpty) yield rest;
}
