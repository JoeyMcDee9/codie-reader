import 'dart:convert';
import 'dart:io';
import 'package:codie_bridge_core/codie_bridge_core.dart';

Future<void> main(List<String> args) async {
  final config = BridgeConfig.fromJson(jsonDecode(await File(args[0]).readAsString()) as Map<String, dynamic>);
  final id = config.identity;
  final code = BridgeSetupCode(publicKey: id.publicKey, token: id.token, certFingerprint: id.certFingerprint);
  for (final uri in [Uri.parse('https://${args[1]}:47827'), if (args.length > 2) BridgeResolver.endpointUri(args[2], 47827)]) {
    final sw = Stopwatch()..start();
    final ok = await BridgeResolver(code).ping(uri);
    print('$uri ping with token: $ok (${sw.elapsedMilliseconds} ms)');
    if (!ok) continue;
    final client = pinnedHttpClient(code.certFingerprint);
    final req = await client.getUrl(uri.replace(path: '/v1/api/auth/bootstrap'));
    bridgeHeaders(code).forEach(req.headers.set);
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    print('  CODE27 via bridge: HTTP ${res.statusCode}, device_logged_in=${(jsonDecode(body)['data'] as Map)['device_logged_in']}');
    client.close();
  }
  exit(0);
}
