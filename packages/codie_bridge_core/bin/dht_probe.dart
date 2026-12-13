import 'dart:typed_data';
import 'package:codie_bridge_core/src/dht.dart';
import 'package:cryptography/cryptography.dart';

Future<void> main() async {
  final kp = await Ed25519().newKeyPair();
  final pub = Uint8List.fromList((await kp.extractPublicKey()).bytes);
  final salt = Uint8List.fromList('codie-probe'.codeUnits);
  final dht = DhtClient();
  final sw = Stopwatch()..start();
  final put = await dht.putMutable(kp, salt, {'a': '1.2.3.4', 'p': 1234}, seq: 1);
  print('put: stored on ${put.value}/${put.respondingNodes} nodes, external ip ${put.externalIp?.address} in ${sw.elapsed}');
  sw.reset();
  final dht2 = DhtClient();
  final got = await dht2.getMutable(pub, salt);
  print('get: seq ${got.value?.seq} value ${got.value == null ? null : String.fromCharCodes(got.value!.value)} in ${sw.elapsed}');
  dht.close(); dht2.close();
}
