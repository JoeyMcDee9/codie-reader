import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:async/async.dart';
import 'package:codie_reader/integrations/codie/code27/code27_client.dart';
import 'package:codie_reader/integrations/codie/code27/code27_codie_api.dart';
import 'package:codie_reader/integrations/codie/code27/code27_credentials.dart';
import 'package:codie_reader/integrations/codie/code27/code27_turn_audio.dart';
import 'package:codie_reader/integrations/codie/codie_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// In-memory stand-in for CODE27's audio WebSocket.
class FakeWs with StreamChannelMixin implements WebSocketChannel {
  final _server = StreamController<dynamic>();
  final sent = <Map<String, dynamic>>[];
  late final _FakeSink _sink = _FakeSink(this);
  Uri? uri;
  Map<String, String>? headers;
  void Function(Map<String, dynamic> msg)? onClientMessage;

  void serverJson(Map<String, dynamic> m) => _server.add(jsonEncode(m));
  void serverFrame(int seq, List<int> audio) {
    final b = ByteData(4)..setUint32(0, seq, Endian.big);
    _server.add(Uint8List.fromList([...b.buffer.asUint8List(), ...audio]));
  }

  void serverClose() => _server.close();

  @override
  Stream get stream => _server.stream;
  @override
  WebSocketSink get sink => _sink;
  Object? readyError;
  @override
  Future<void> get ready => readyError == null ? Future.value() : Future.error(readyError!);
  @override
  String? get protocol => null;
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
}

class _FakeSink extends DelegatingStreamSink<dynamic> implements WebSocketSink {
  _FakeSink(this.ws) : super(StreamController<dynamic>());
  final FakeWs ws;

  @override
  void add(dynamic data) {
    final m = jsonDecode(data as String) as Map<String, dynamic>;
    ws.sent.add(m);
    ws.onClientMessage?.call(m);
  }

  @override
  Future close([int? closeCode, String? closeReason]) async {
    if (!ws._server.isClosed) await ws._server.close();
  }
}

/// Plays one spoken reply (2 segments, 3 frames) and completes after the
/// client acknowledges the final sequence.
void scriptReply(FakeWs ws) {
  ws.serverJson({'type': 'ready', 'turn_id': 't1'});
  ws.serverJson({
    'type': 'audio.start',
    'sequence': 0,
    'segment': 1,
    'audio': {'format': 'mp3', 'container': 'mp3', 'sample_rate': 24000, 'channels': 1},
  });
  ws.serverFrame(1, [1, 2]);
  ws.serverFrame(2, [3]);
  ws.serverJson({'type': 'audio.segment.end', 'sequence': 2, 'segment': 1});
  ws.serverJson({
    'type': 'audio.start',
    'sequence': 2,
    'segment': 2,
    'audio': {'format': 'opus', 'container': 'ogg', 'sample_rate': 48000, 'channels': 1},
  });
  ws.serverFrame(3, [4, 5, 6]);
  ws.serverJson({'type': 'audio.segment.end', 'sequence': 3, 'segment': 2});
  ws.serverJson({'type': 'audio.end', 'sequence': 3});
  ws.onClientMessage = (m) {
    if (m['type'] == 'audio.ack' && m['sequence'] == 3) {
      ws.serverJson({
        'type': 'turn.end',
        'turn': {'turn_id': 't1', 'state': 'completed'},
      });
    }
  };
}

void main() {
  test('assembles segments, parses sequences and acks the final sequence', () async {
    final ws = FakeWs();
    scriptReply(ws);
    final audio = await Code27TurnAudio.connect(
      uri: Uri.parse('ws://100.64.0.1:8080/v1/ws/chat/turns/t1/audio'),
      signedHeaders: {'X-Local-Sig': 'abc', 'X-Local-User-Id': 'u', 'X-Local-Timestamp': '1'},
      connector: (uri, headers) => ws
        ..uri = uri
        ..headers = headers,
    );
    final segs = await audio.segments.toList();
    expect(segs.map((s) => s.bytes.toList()), [
      [1, 2, 3],
      [4, 5, 6],
    ]);
    expect(segs.map((s) => s.mimeType), ['audio/mpeg', 'audio/ogg']);
    expect(segs.last.sampleRate, 48000);
    // Exactly one ack, with the final sequence, after audio.end (an earlier
    // ack fails the turn on a real device).
    expect(ws.sent.where((m) => m['type'] == 'audio.ack').toList(), [
      {'type': 'audio.ack', 'sequence': 3},
    ]);
    // Signature goes in snake_case query parameters (confirmed on a device).
    expect(ws.uri!.queryParameters, {'sig': 'abc', 'user_id': 'u', 'timestamp': '1'});
  });

  test('fails cleanly if the socket closes before ready', () async {
    final ws = FakeWs();
    ws.serverClose();
    expect(
      Code27TurnAudio.connect(
        uri: Uri.parse('ws://x/v1/ws/chat/turns/t1/audio'),
        signedHeaders: const {},
        connector: (_, _) => ws,
      ),
      throwsA(isA<CodieApiException>()),
    );
  });

  test('a refused upgrade (ready fails) is reported, not left unhandled', () async {
    final ws = FakeWs()..readyError = const SocketException('401');
    expect(
      Code27TurnAudio.connect(
        uri: Uri.parse('ws://x/v1/ws/chat/turns/t1/audio'),
        signedHeaders: const {},
        connector: (_, _) => ws,
      ),
      throwsA(isA<CodieApiException>()),
    );
  });

  group('converse(voice: true)', () {
    const creds = Code27Credentials(userId: 'user-42', localSecret: 's3cr3t');
    const req = CompanionRequest(intent: CompanionIntent.chat, message: 'Hi Codie');

    (Code27CodieApi, List<(String, String, String)>) build({required WsConnector connector}) {
      final calls = <(String, String, String)>[];
      var polls = 0;
      final dio = Dio()
        ..httpClientAdapter = _Routes(calls, (method, path, body) {
          if (path.endsWith('/data/user/slot')) return {'slot_number': 1, 'selected_cloth': 1};
          if (method == 'POST' && path.endsWith('/chat/turns')) {
            return {'turn_id': 't1', 'state': 'queued', 'assistant_text': ''};
          }
          if (path.endsWith('/chat/turns/t1/cancel')) return {'turn_id': 't1', 'state': 'cancelled'};
          if (path.endsWith('/chat/turns/t1')) {
            polls++;
            return polls < 2
                ? {'turn_id': 't1', 'state': 'responding', 'assistant_text': 'Hello'}
                : {'turn_id': 't1', 'state': 'completed', 'assistant_text': 'Hello!'};
          }
          return null;
        });
      final api = Code27CodieApi(
        Code27Client(baseUrl: 'http://100.64.0.1:8080', credentials: creds, dio: dio),
        pollInterval: const Duration(milliseconds: 5),
      )..wsConnector = connector;
      return (api, calls);
    }

    test('requests client speech and merges text with voice segments', () async {
      final ws = FakeWs();
      scriptReply(ws);
      final (api, calls) = build(connector: (uri, _) {
        expect(uri.path, '/v1/ws/chat/turns/t1/audio');
        expect(uri.scheme, 'ws');
        return ws;
      });
      final events = await api.converse(req, voice: true).toList();
      final text = events.whereType<ReplyText>().map((e) => e.delta).join();
      final audio = events.whereType<ReplyAudio>().toList();
      expect(text, 'Hello!');
      expect(audio, hasLength(2));
      final post = calls.firstWhere((c) => c.$1 == 'POST' && c.$2.endsWith('/chat/turns'));
      expect((jsonDecode(post.$3) as Map)['output'], {'speech': 'client'});
    });

    test('falls back to text-only (and cancels the voice turn) if the stream fails', () async {
      final ws = FakeWs()..serverClose();
      final (api, calls) = build(connector: (_, _) => ws);
      final events = await api.converse(req, voice: true).toList();
      expect(events.first, isA<ReplyVoiceUnavailable>());
      expect(events.whereType<ReplyText>().map((e) => e.delta).join(), 'Hello!');
      expect(calls.any((c) => c.$2.endsWith('/chat/turns/t1/cancel')), isTrue);
      final posts = calls.where((c) => c.$1 == 'POST' && c.$2.endsWith('/chat/turns')).toList();
      expect((jsonDecode(posts.last.$3) as Map)['output'], {'speech': 'none'});
      // Later replies skip the broken stream immediately.
      final again = await api.converse(req, voice: true).toList();
      expect(again.first, isA<ReplyVoiceUnavailable>());
    });
  });
}

class _Routes implements HttpClientAdapter {
  _Routes(this.calls, this.handler);
  final List<(String, String, String)> calls;
  final Object? Function(String method, String path, String body) handler;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final text = body == null ? '' : utf8.decode(await body.expand((b) => b).toList());
    calls.add((o.method, o.uri.path, text));
    final data = handler(o.method, o.uri.path, text);
    if (data == null) return ResponseBody.fromString('{"success":false}', 404, headers: _h);
    return ResponseBody.fromString(jsonEncode({'success': true, 'data': data}), 200, headers: _h);
  }

  static const _h = {
    Headers.contentTypeHeader: ['application/json'],
  };

  @override
  void close({bool force = false}) {}
}
