import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../codie_api.dart';

/// How the LocalHMAC signature is attached to the WebSocket upgrade.
///
/// The spec only says "LocalHMAC query parameters on upgrade". These names
/// were confirmed against a real CODE27 (firmware 261125204) on 2026-12-11:
/// the same signed values as the HTTP headers, as snake_case query
/// parameters. Other spellings get 401 "Missing websocket auth query".
class Code27WsAuth {
  static const _names = {
    'X-Local-Timestamp': 'timestamp',
    'X-Local-Nonce': 'nonce',
    'X-Local-Payload-Mode': 'payload_mode',
    'X-Local-Body-Hash': 'body_hash',
    'X-Local-User-Id': 'user_id',
    'X-Local-Session-Id': 'session_id',
    'X-Local-Sig': 'sig',
  };

  static Map<String, String> queryParams(Map<String, String> signedHeaders) => {
        for (final e in signedHeaders.entries)
          if (_names.containsKey(e.key)) _names[e.key]!: e.value,
      };
}

typedef WsConnector = WebSocketChannel Function(Uri uri, Map<String, String> headers);

WebSocketChannel _defaultConnector(Uri uri, Map<String, String> headers) =>
    IOWebSocketChannel.connect(uri, headers: headers, connectTimeout: const Duration(seconds: 10));

/// Client side of `chat-turn-audio-v1` (/v1/ws/chat/turns/{turn_id}/audio)
/// for `output.speech = client`: receives Codie's real TTS voice.
///
/// Server → client:
/// - `ready`
/// - `audio.start` {segment, audio{format, container, sample_rate, channels}}
/// - binary frames: uint32 big-endian sequence (starting at 1) + ≤16 KiB of audio
/// - `audio.segment.end`, `audio.end`, `turn.end`
///
/// Client → server: `audio.ack` {sequence}, sent once, after `audio.end`,
/// with the final sequence. Verified on a real CODE27: acking earlier (e.g.
/// at `audio.segment.end`) fails the turn with INVALID_TURN_STATE.
class Code27TurnAudio {
  Code27TurnAudio._(this._channel) {
    // connect() awaits this; if it fails after connect() has already given
    // up (e.g. on close), the error must not surface as unhandled.
    _ready.future.ignore();
  }

  final WebSocketChannel _channel;

  /// Optional protocol trace (control messages, frame headers, acks).
  static void Function(String line)? debugLog;

  final _segments = StreamController<VoiceSegment>();
  final _ready = Completer<void>();

  _SegmentBuilder? _current;
  int _lastSeq = 0;

  /// Complete audio segments (roughly one per spoken sentence), in order.
  Stream<VoiceSegment> get segments => _segments.stream;

  /// Opens the socket and waits for `ready`. The turn must have been created
  /// less than 15 s ago.
  static Future<Code27TurnAudio> connect({
    required Uri uri,
    required Map<String, String> signedHeaders,
    WsConnector? connector,
    Duration readyTimeout = const Duration(seconds: 12),
  }) async {
    final withQuery = uri.replace(queryParameters: {
      ...uri.queryParameters,
      ...Code27WsAuth.queryParams(signedHeaders),
    });
    final channel = (connector ?? _defaultConnector)(withQuery, const {});
    final audio = Code27TurnAudio._(channel).._listen();
    try {
      // A refused upgrade (e.g. 401) surfaces on channel.ready. It must be
      // awaited here, or it escapes as an unhandled async error.
      await channel.ready.timeout(readyTimeout);
      await audio._ready.future.timeout(readyTimeout);
    } catch (e) {
      await audio.close();
      throw CodieApiException("Couldn't open Codie's voice stream.", cause: e);
    }
    return audio;
  }

  void _listen() {
    _channel.stream.listen(
      (msg) {
        if (msg is String) {
          debugLog?.call('<- $msg');
          _onControl(jsonDecode(msg) as Map<String, dynamic>);
        } else if (msg is List<int>) {
          _onBinary(msg is Uint8List ? msg : Uint8List.fromList(msg));
        }
      },
      onError: (Object e) {
        if (!_ready.isCompleted) _ready.completeError(e);
        _finish(error: e);
      },
      onDone: () {
        if (!_ready.isCompleted) {
          _ready.completeError(CodieApiException('Voice stream closed before it was ready.'));
        }
        _finish();
      },
      cancelOnError: true,
    );
  }

  void _onControl(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'ready':
        if (!_ready.isCompleted) _ready.complete();
      case 'audio.start':
        final a = (m['audio'] as Map?)?.cast<String, dynamic>() ?? const {};
        _current = _SegmentBuilder(
          format: a['format'] as String? ?? 'mp3',
          container: a['container'] as String? ?? 'mp3',
          sampleRate: (a['sample_rate'] as num?)?.toInt() ?? 0,
          channels: (a['channels'] as num?)?.toInt() ?? 1,
        );
      case 'audio.segment.end':
        _emitCurrent();
      case 'audio.end':
        _emitCurrent();
        final finalSeq = (m['sequence'] as num?)?.toInt() ?? _lastSeq;
        _ack(finalSeq > _lastSeq ? finalSeq : _lastSeq);
      case 'turn.end':
        _finish();
        _channel.sink.close();
    }
  }

  void _onBinary(Uint8List frame) {
    if (frame.length < 4) return;
    _lastSeq = ByteData.sublistView(frame, 0, 4).getUint32(0, Endian.big);
    debugLog?.call('<- [binary seq=$_lastSeq bytes=${frame.length - 4}]');
    (_current ??= _SegmentBuilder.unknown()).add(Uint8List.sublistView(frame, 4));
  }

  void _emitCurrent() {
    final seg = _current?.build();
    _current = null;
    if (seg != null && !_segments.isClosed) _segments.add(seg);
  }

  void _ack(int sequence) {
    if (sequence <= 0) return;
    final msg = jsonEncode({'type': 'audio.ack', 'sequence': sequence});
    debugLog?.call('-> $msg');
    _channel.sink.add(msg);
  }

  void _finish({Object? error}) {
    if (_segments.isClosed) return;
    _emitCurrent();
    if (error != null) _segments.addError(error);
    _segments.close();
  }

  /// Cancels the turn on the server and closes the socket.
  Future<void> cancel() async {
    try {
      _channel.sink.add(jsonEncode({'type': 'turn.cancel'}));
    } catch (_) {}
    await close();
  }

  Future<void> close() async {
    _finish();
    await _channel.sink.close();
  }
}

class _SegmentBuilder {
  _SegmentBuilder({required this.format, required this.container, required this.sampleRate, required this.channels});
  _SegmentBuilder.unknown() : this(format: 'mp3', container: 'mp3', sampleRate: 0, channels: 1);

  final String format;
  final String container;
  final int sampleRate;
  final int channels;
  final _bytes = BytesBuilder(copy: false);

  void add(Uint8List b) => _bytes.add(b);

  VoiceSegment? build() {
    if (_bytes.isEmpty) return null;
    final mime = switch (container) {
      'wav' => 'audio/wav',
      'ogg' => 'audio/ogg',
      _ => 'audio/mpeg',
    };
    return VoiceSegment(bytes: _bytes.takeBytes(), mimeType: mime, sampleRate: sampleRate, channels: channels);
  }
}
