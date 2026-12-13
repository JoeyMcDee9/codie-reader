import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:codie_bridge_core/codie_bridge_core.dart';

Future<void> main(List<String> args) async {
  final file = File(args[0]);
  final config = await BridgeConfig.loadOrCreate(file);
  final svc = BridgeService(config, file);
  svc.log.listen((e) => print('  [bridge] ${e.message}'));
  await svc.start();
  final s = svc.status;
  print('device: ${s.device} ${s.deviceUrl} ${s.deviceError ?? ''}');
  print('proxy: ${s.proxy} port ${s.port} ${s.proxyError ?? ''}');
  while (s.dht == CheckState.unknown || s.dht == CheckState.working) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  print('upnp: ${s.upnp} ${s.upnpError ?? ''} | lan ${s.lanIp} | v4 ${s.publicIpv4} | v6 ${s.ipv6}');
  print('dht: ${s.dht} nodes ${s.publishedNodes} ${s.dhtError ?? ''} | reachability ${s.reachability}');
  final code = svc.setupCode();
  print('setup code (${code.encode().length} chars)');

  // As the phone would, without the LAN hint: DHT lookup only.
  final noLan = BridgeSetupCode(publicKey: code.publicKey, token: code.token, certFingerprint: code.certFingerprint);
  final sw = Stopwatch()..start();
  final r = await BridgeResolver(noLan).resolve(log: (m) => print('  [phone] $m'));
  print('resolved via DHT: ${r?.baseUri} (${r?.source}) in ${sw.elapsed}');

  final lan = await BridgeResolver(code).resolve();
  print('resolved via LAN: ${lan?.baseUri}');
  final client = pinnedHttpClient(code.certFingerprint);
  final req = await client.getUrl(lan!.baseUri.replace(path: '/v1/api/auth/bootstrap'));
  bridgeHeaders(code).forEach(req.headers.set);
  final res = await req.close();
  print('bootstrap through bridge: ${res.statusCode} ${(await res.transform(utf8.decoder).join()).substring(0, 120)}');
  final bad = await client.getUrl(lan.baseUri.replace(path: '/v1/api/auth/bootstrap'));
  final badRes = await bad.close();
  print('without token: ${badRes.statusCode}');
  // Wrong certificate pin must fail.
  final wrong = BridgeSetupCode(publicKey: code.publicKey, token: code.token, certFingerprint: Uint8List.fromList(List.filled(32, 1)));
  print('wrong pin ping: ${await BridgeResolver(wrong).ping(lan.baseUri)}');
  client.close();
  await svc.stop();
  exit(0);
}
