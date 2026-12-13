import 'dart:convert';
import 'dart:typed_data';

/// Minimal bencode (BitTorrent encoding) for the DHT's KRPC messages.
///
/// Values: [int], [Uint8List] (byte strings), [String] (encoded as UTF-8
/// byte strings), [List], and [Map] with String keys. Decoding always yields
/// [Uint8List] for byte strings; use [bstr] to read them as text.
class Bencode {
  static Uint8List encode(Object value) {
    final out = BytesBuilder(copy: false);
    _encode(value, out);
    return out.takeBytes();
  }

  static void _encode(Object value, BytesBuilder out) {
    if (value is int) {
      out.add(ascii.encode('i${value}e'));
    } else if (value is Uint8List) {
      out.add(ascii.encode('${value.length}:'));
      out.add(value);
    } else if (value is String) {
      _encode(Uint8List.fromList(utf8.encode(value)), out);
    } else if (value is List) {
      out.addByte(0x6c); // l
      for (final v in value) {
        _encode(v as Object, out);
      }
      out.addByte(0x65); // e
    } else if (value is Map) {
      out.addByte(0x64); // d
      // Keys sorted as raw byte strings.
      final keys = value.keys.map((k) => k as String).toList()
        ..sort((a, b) => _compareBytes(utf8.encode(a), utf8.encode(b)));
      for (final k in keys) {
        _encode(k, out);
        _encode(value[k] as Object, out);
      }
      out.addByte(0x65);
    } else {
      throw ArgumentError('Cannot bencode ${value.runtimeType}');
    }
  }

  static int _compareBytes(List<int> a, List<int> b) {
    final n = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < n; i++) {
      if (a[i] != b[i]) return a[i] - b[i];
    }
    return a.length - b.length;
  }

  /// Decodes one complete value; throws [FormatException] on bad input or
  /// trailing bytes.
  static Object decode(List<int> bytes) {
    final d = _Decoder(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    final v = d.value();
    if (d.pos != d.b.length) throw const FormatException('Trailing bytes after bencoded value');
    return v;
  }

  /// Raw bytes of the value at the start of [bytes] (used to re-sign BEP 44
  /// values exactly as received).
  static Uint8List rawValue(List<int> bytes) {
    final d = _Decoder(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    d.value();
    return Uint8List.sublistView(d.b, 0, d.pos);
  }
}

String? bstr(Object? v) => v is Uint8List ? utf8.decode(v, allowMalformed: true) : v as String?;

class _Decoder {
  _Decoder(this.b);
  final Uint8List b;
  int pos = 0;

  int _byte() {
    if (pos >= b.length) throw const FormatException('Truncated bencode');
    return b[pos];
  }

  Object value() {
    final c = _byte();
    if (c == 0x69) {
      // i<int>e
      final end = b.indexOf(0x65, pos);
      if (end < 0) throw const FormatException('Unterminated integer');
      final n = int.parse(ascii.decode(b.sublist(pos + 1, end)));
      pos = end + 1;
      return n;
    }
    if (c == 0x6c) {
      pos++;
      final list = <Object>[];
      while (_byte() != 0x65) {
        list.add(value());
      }
      pos++;
      return list;
    }
    if (c == 0x64) {
      pos++;
      final map = <String, Object>{};
      while (_byte() != 0x65) {
        final k = value();
        if (k is! Uint8List) throw const FormatException('Dictionary key is not a string');
        map[utf8.decode(k, allowMalformed: true)] = value();
      }
      pos++;
      return map;
    }
    if (c >= 0x30 && c <= 0x39) {
      final colon = b.indexOf(0x3a, pos);
      if (colon < 0) throw const FormatException('Bad string length');
      final len = int.parse(ascii.decode(b.sublist(pos, colon)));
      final start = colon + 1;
      if (len < 0 || start + len > b.length) throw const FormatException('String overruns input');
      pos = start + len;
      return Uint8List.sublistView(b, start, start + len);
    }
    throw FormatException('Unexpected byte $c at $pos');
  }
}
