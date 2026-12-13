import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'bencode.dart';
import 'dht.dart';

/// DHT salt for bridge address records (BEP 44 target = SHA1(pubkey+salt)).
final bridgeDhtSalt = Uint8List.fromList(utf8.encode('codie-bridge-addr-v1'));

/// Where a bridge can currently be reached. Published to the DHT encrypted,
/// so the nodes storing it can't see whose home address it is.
class BridgeAddress {
  BridgeAddress({this.ipv4, this.ipv6, required this.port, this.lanHost, required this.updated});
  final String? ipv4;
  final String? ipv6;
  final int port;
  final String? lanHost;
  final DateTime updated;

  /// Endpoints to try from outside the home, IPv6 first (no NAT involved).
  List<(String, int)> get publicEndpoints => [
        if (ipv6 != null) (ipv6!, port),
        if (ipv4 != null) (ipv4!, port),
      ];

  Map<String, Object> toJson() => {
        if (ipv4 != null) 'v4': ipv4!,
        if (ipv6 != null) 'v6': ipv6!,
        'p': port,
        if (lanHost != null) 'l': lanHost!,
        't': updated.millisecondsSinceEpoch ~/ 1000,
      };

  factory BridgeAddress.fromJson(Map<String, dynamic> j) => BridgeAddress(
        ipv4: j['v4'] as String?,
        ipv6: j['v6'] as String?,
        port: j['p'] as int,
        lanHost: j['l'] as String?,
        updated: DateTime.fromMillisecondsSinceEpoch(((j['t'] as int?) ?? 0) * 1000),
      );

  @override
  String toString() => 'BridgeAddress(v4: $ipv4, v6: $ipv6, port: $port, lan: $lanHost, updated: $updated)';
}

class AddressRecordCodec {
  static final _aead = AesGcm.with256bits();

  static Future<SecretKey> _key(List<int> token) => Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
        secretKey: SecretKey(token),
        info: utf8.encode('codie-bridge address record v1'),
        nonce: const <int>[],
      );

  static Future<Uint8List> seal(BridgeAddress a, List<int> token) async {
    final box = await _aead.encrypt(utf8.encode(jsonEncode(a.toJson())), secretKey: await _key(token));
    return box.concatenation();
  }

  /// Returns null if the record wasn't sealed with [token].
  static Future<BridgeAddress?> open(Uint8List sealed, List<int> token) async {
    try {
      final box = SecretBox.fromConcatenation(sealed, nonceLength: 12, macLength: 16);
      final clear = await _aead.decrypt(box, secretKey: await _key(token));
      return BridgeAddress.fromJson(jsonDecode(utf8.decode(clear)) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Publishes [a] under the bridge's DHT key. [seq] must grow with every
  /// change; Unix seconds work.
  static Future<DhtResult<int>> publish(DhtClient dht, SimpleKeyPair keyPair, List<int> token, BridgeAddress a) async {
    final sealed = await seal(a, token);
    return dht.putMutable(keyPair, bridgeDhtSalt, sealed, seq: a.updated.millisecondsSinceEpoch ~/ 1000);
  }

  static Future<BridgeAddress?> lookup(DhtClient dht, Uint8List publicKey, List<int> token) async {
    final res = await dht.getMutable(publicKey, bridgeDhtSalt);
    final item = res.value;
    if (item == null) return null;
    final v = Bencode.decode(item.value);
    if (v is! Uint8List) return null;
    return open(v, token);
  }
}
