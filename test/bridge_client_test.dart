import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codie_bridge_core/codie_bridge_core.dart';
import 'package:codie_bridge_core/src/proxy.dart' show BridgeProxy;
import 'package:codie_reader/integrations/codie/code27/code27_bridge_link.dart';
import 'package:codie_reader/integrations/codie/code27/code27_client.dart';
import 'package:codie_reader/integrations/codie/code27/code27_credentials.dart';
import 'package:flutter_test/flutter_test.dart';

/// A real bridge proxy (from codie_bridge_core) in front of a fake CODE27,
/// reached by the app's real client through a Code27BridgeLink.
void main() {
  late HttpServer device;
  late BridgeIdentity id;
  late BridgeProxy proxy;
  final seen = <HttpHeaders>[];

  setUpAll(() async {
    device = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    device.listen((req) async {
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.add(jsonEncode({'type': 'ready', 'query': req.uri.queryParameters['sig']}));
        await ws.close();
        return;
      }
      seen.add(req.headers);
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'success': true, 'data': {'path': req.uri.path}}));
      await req.response.close();
    });
    id = await BridgeIdentity.generate();
    proxy = BridgeProxy(
      deviceBaseUri: Uri.parse('http://127.0.0.1:${device.port}'),
      token: id.token,
      context: id.securityContext(),
    );
    await proxy.start(0);
  });

  tearDownAll(() async {
    await proxy.stop();
    await device.close(force: true);
  });

  BridgeSetupCode code({int? port, List<int>? fingerprint}) => BridgeSetupCode(
        publicKey: id.publicKey,
        token: id.token,
        certFingerprint: fingerprint == null ? id.certFingerprint : Uint8List.fromList(fingerprint),
        lanHost: '127.0.0.1',
        lanPort: port ?? proxy.port,
      );

  const creds = Code27Credentials(userId: 'u1', localSecret: 'secret', sessionId: 's1');

  test('signed requests pass through the bridge unchanged, minus the token', () async {
    final client = Code27Client(bridge: Code27BridgeLink(code(), useDht: false), credentials: creds);
    final data = await client.get('/data/user/slot') as Map;
    expect(data['path'], '/v1/api/data/user/slot');
    final h = seen.last;
    expect(h.value('x-local-user-id'), 'u1');
    expect(h.value('x-local-sig'), isNotEmpty);
    expect(h.value(bridgeTokenHeader), isNull, reason: 'the bridge token must not reach CODE27');
    client.close();
  });

  test('voice WebSockets go through the bridge with their auth query', () async {
    final link = Code27BridgeLink(code(), useDht: false);
    final client = Code27Client(bridge: link, credentials: creds);
    final uri = await client.wsUri('/v1/ws/chat/turns/t1/audio');
    expect(uri.scheme, 'wss');
    final ch = client.wsConnector!(uri.replace(queryParameters: {'sig': 'abc'}), const {});
    final first = jsonDecode(await ch.stream.first as String) as Map;
    expect(first, {'type': 'ready', 'query': 'abc'});
    client.close();
  });

  test('a wrong certificate pin is refused', () async {
    final link = Code27BridgeLink(code(fingerprint: List.filled(32, 7)), useDht: false);
    final client = Code27Client(bridge: link, credentials: creds);
    await expectLater(
      client.get('/data/user/slot'),
      throwsA(isA<Code27Exception>().having((e) => e.code, 'code', 'BRIDGE_UNREACHABLE')),
    );
    client.close();
  });

  test('when the connection breaks, the bridge is found again and the request retried', () async {
    final link = Code27BridgeLink(code(), useDht: false);
    final client = Code27Client(bridge: link, credentials: creds);
    await client.get('/auth/ping');
    expect(link.current, isNotNull);
    // Restart the bridge (e.g. the PC rebooted): the client's open
    // connection dies. The next request must reconnect on its own.
    final port = proxy.port!;
    await proxy.stop();
    await proxy.start(port);
    final data = await client.get('/auth/ping') as Map;
    expect(data['path'], '/v1/api/auth/ping');
    client.close();
  });

  test('a bridge that is off gives a clear error, not a hang', () async {
    final port = proxy.port!;
    await proxy.stop();
    final client = Code27Client(bridge: Code27BridgeLink(code(port: port), useDht: false), credentials: creds);
    await expectLater(
      client.get('/auth/ping'),
      throwsA(isA<Code27Exception>().having((e) => e.message, 'message', contains('bridge PC is on'))),
    );
    client.close();
    await proxy.start(port);
  });
}
