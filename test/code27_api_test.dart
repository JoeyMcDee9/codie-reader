import 'dart:convert';
import 'dart:typed_data';

import 'package:codie_reader/integrations/codie/code27/code27_client.dart';
import 'package:codie_reader/integrations/codie/code27/code27_codie_api.dart';
import 'package:codie_reader/integrations/codie/code27/code27_credentials.dart';
import 'package:codie_reader/integrations/codie/code27/code27_signer.dart';
import 'package:codie_reader/integrations/codie/codie_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake transport: maps "METHOD path" (path relative to /v1/api) to handlers.
class FakeDevice implements HttpClientAdapter {
  FakeDevice(this.routes);
  final Map<String, Object? Function(RequestOptions, String body)> routes;
  final requests = <(RequestOptions, String)>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final bytes = body == null ? <int>[] : await body.expand((b) => b).toList();
    final text = utf8.decode(bytes);
    requests.add((o, text));
    final rel = o.uri.path.replaceFirst(code27ApiPrefix, '');
    final h = routes['${o.method} $rel'];
    if (h == null) return ResponseBody.fromString('{"success":false,"code":"NOT_FOUND"}', 404, headers: _json);
    final r = h(o, text);
    if (r is ResponseBody) return r;
    return ResponseBody.fromString(jsonEncode({'success': true, 'data': r}), 200, headers: _json);
  }

  static const _json = {
    Headers.contentTypeHeader: ['application/json'],
  };

  @override
  void close({bool force = false}) {}
}

const _creds = Code27Credentials(userId: 'user-42', localSecret: 's3cr3t', sessionId: 'sess-1');

Code27CodieApi _api(FakeDevice device) {
  final dio = Dio()..httpClientAdapter = device;
  return Code27CodieApi(
    Code27Client(baseUrl: 'http://100.64.0.1:8080', credentials: _creds, dio: dio),
    pollInterval: Duration.zero,
  );
}

void main() {
  group('Code27Signer', () {
    test('matches reference HMAC (computed independently with Python hmac)', () {
      final body = utf8.encode('{"a":1}');
      final hash = Code27Signer.bodyHash(body);
      expect(hash, '015abd7f5cc57a2dd94b7590f04ad8084273905ee33ec5cebeae62276a97f862');
      final canonical = Code27Signer.canonicalString(
        method: 'post',
        path: '/v1/api/data/user/tts/utterances',
        timestamp: '1700000000',
        nonce: 'nonce123',
        payloadMode: 'json',
        bodyHash: hash,
        userId: 'user-42',
      );
      expect(Code27Signer(_creds).sign(canonical),
          '4a0c742102b7039d262727fcc4c84166846645125903fcf933f45ce98a145b2e');
    });

    test('empty body hash and headers', () {
      expect(Code27Signer.emptyBodyHash, 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
      final h = Code27Signer(_creds, clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000123))
          .headersFor(method: 'GET', path: '/v1/api/data/user/slot', payloadMode: 'empty', body: const []);
      expect(h['X-Local-Timestamp'], '1700000000'); // seconds, not ms
      expect(h['X-Local-User-Id'], 'user-42');
      expect(h['X-Local-Session-Id'], 'sess-1');
      expect(h['X-Local-Nonce']!.contains('|'), isFalse);
      expect(h['X-Local-Sig'], hasLength(64));
    });
  });

  test('requests are signed over the exact body bytes and full path', () async {
    final device = FakeDevice({
      'GET /data/user/slot': (_, _) => {'slot_number': 2, 'selected_cloth': 1},
      'POST /data/user/chat/turns': (_, _) => {'turn_id': 't0', 'state': 'completed', 'assistant_text': 'Hi'},
    });
    const req = CompanionRequest(intent: CompanionIntent.chat, message: 'Hello');
    expect(await _api(device).chatStream(req).join(), 'Hi');
    final (post, body) = device.requests.last;
    expect(post.headers['X-Local-Payload-Mode'], PayloadMode.json);
    expect(post.headers['X-Local-Body-Hash'], Code27Signer.bodyHash(utf8.encode(body)));
    final canonical = Code27Signer.canonicalString(
      method: 'POST',
      path: '/v1/api/data/user/chat/turns',
      timestamp: post.headers['X-Local-Timestamp'] as String,
      nonce: post.headers['X-Local-Nonce'] as String,
      payloadMode: PayloadMode.json,
      bodyHash: post.headers['X-Local-Body-Hash'] as String,
      userId: 'user-42',
    );
    expect(post.headers['X-Local-Sig'], Code27Signer(_creds).sign(canonical));
    final sent = jsonDecode(body) as Map<String, dynamic>;
    expect(sent['slot'], 2);
    expect(sent['input'], {'type': 'text', 'text': 'Hello'});

    final (get, _) = device.requests.first;
    expect(get.headers['X-Local-Payload-Mode'], PayloadMode.empty);
    expect(get.headers['X-Local-Body-Hash'], Code27Signer.emptyBodyHash);
  });

  test('chat turn: posts text input and emits growing assistant_text until terminal', () async {
    var polls = 0;
    final device = FakeDevice({
      'GET /data/user/slot': (_, _) => {'slot_number': 1, 'selected_cloth': 1},
      'POST /data/user/chat/turns': (_, _) => {'turn_id': 't1', 'state': 'queued', 'assistant_text': ''},
      'GET /data/user/chat/turns/t1': (_, _) {
        polls++;
        return switch (polls) {
          1 => {'turn_id': 't1', 'state': 'responding', 'assistant_text': 'Hello'},
          2 => {'turn_id': 't1', 'state': 'responding', 'assistant_text': 'Hello there'},
          _ => {'turn_id': 't1', 'state': 'completed', 'assistant_text': 'Hello there!'},
        };
      },
    });
    const req = CompanionRequest(
      intent: CompanionIntent.askAboutSelection,
      message: 'What do you think?',
      bookTitle: 'Alice',
    );
    final chunks = await _api(device).chatStream(req).toList();
    expect(chunks, ['Hello', ' there', '!']);
    final body = jsonDecode(device.requests[1].$2) as Map<String, dynamic>;
    expect(body['input'], {'type': 'text', 'text': contains('Alice')});
    // Used away from the device: nothing is ever played on CODE27.
    expect(body['output'], {'speech': 'none'});
    expect(body['retention'], 'full');
    expect(body['slot'], 1);
    expect(body['request_id'], isNotEmpty);
  });

  test('failed turn surfaces a readable error', () async {
    final device = FakeDevice({
      'GET /data/user/slot': (_, _) => {'slot_number': 1},
      'POST /data/user/chat/turns': (_, _) => {
            'turn_id': 't2',
            'state': 'failed',
            'error': {'code': 'DEVICE_BUSY', 'message': 'busy'},
          },
    });
    const req = CompanionRequest(intent: CompanionIntent.chat, message: 'hi');
    expect(
      _api(device).chatStream(req).toList(),
      throwsA(isA<Code27Exception>().having((e) => e.code, 'code', 'DEVICE_BUSY')),
    );
  });

  test('HTTP error envelope maps to friendly message', () async {
    final device = FakeDevice({
      'GET /data/user/slot': (_, _) => ResponseBody.fromString(
            '{"success":false,"code":"INVALID_SIGNATURE","message":"bad sig"}',
            401,
            headers: FakeDevice._json,
          ),
    });
    expect(
      _api(device).chatStream(const CompanionRequest(intent: CompanionIntent.chat, message: 'x')).toList(),
      throwsA(isA<Code27Exception>()
          .having((e) => e.isAuthError, 'auth', isTrue)
          .having((e) => e.message, 'msg', contains('Pair again'))),
    );
  });

  test('presence maps conversation state', () async {
    final device = FakeDevice({
      'GET /data/user/conversation/state': (_, _) => {'state': 'Talking', 'updated_at_ms': 1},
    });
    expect(await _api(device).presence(), CompanionPresence.talking);
    expect(await _api(FakeDevice({})).presence(), CompanionPresence.offline);
  });

  test('renderPromptText folds context and recent text for interjections', () {
    const r = CompanionRequest(
      intent: CompanionIntent.interjection,
      message: 'React briefly.',
      bookTitle: 'Alice',
      locationLabel: 'Page 3',
      recentText: 'The rabbit ran.',
      memories: ['tea party'],
    );
    final text = Code27CodieApi.renderPromptText(r);
    expect(text, contains('"Alice"'));
    expect(text, contains('Page 3'));
    expect(text, contains('tea party'));
    expect(text, contains('The rabbit ran.'));
    expect(text.trim(), endsWith('React briefly.'));
    expect(Code27CodieApi.retentionFor(CompanionIntent.summarizeMemories), 'none');
    final long = Code27CodieApi.renderPromptText(
        CompanionRequest(intent: CompanionIntent.interjection, message: 'x', recentText: 'a' * 20000));
    expect(long.length, lessThanOrEqualTo(16000));
  });
}
