import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codie_bridge_core/codie_bridge_core.dart';
import 'package:codie_bridge_core/src/bencode.dart';
import 'package:convert/convert.dart';
import 'package:test/test.dart';

Uint8List h(String s) => Uint8List.fromList(hex.decode(s));

void main() {
  group('bencode', () {
    test('round trip with sorted keys', () {
      final enc = Bencode.encode({'b': 1, 'a': 'x', 'l': [1, 'y']});
      expect(utf8.decode(enc), 'd1:a1:x1:b' 'i1e1:lli1e1:yee');
      final dec = Bencode.decode(enc) as Map<String, Object>;
      expect(dec['b'], 1);
      expect(bstr(dec['a']), 'x');
    });

    test('rejects trailing bytes and truncation', () {
      expect(() => Bencode.decode(utf8.encode('i1ei2e')), throwsFormatException);
      expect(() => Bencode.decode(utf8.encode('5:ab')), throwsFormatException);
    });
  });

  group('BEP 44 test vectors', () {
    final pub = h('77ff84905a91936367c01360803104f92432fcd904a43511876df5cdf3e7e548');
    final value = Bencode.encode('Hello World!');

    test('signed bytes and target with salt', () {
      final salt = Uint8List.fromList(utf8.encode('foobar'));
      expect(utf8.decode(DhtClient.signedBytes(salt, 1, value)), '4:salt6:foobar3:seqi1e1:v12:Hello World!');
      expect(hex.encode(DhtClient.targetFor(pub, salt)), '411eba73b6f087ca51a3795d9c8c938d365e32c1');
    });

    test('signature verifies (with and without salt)', () async {
      final withSalt = MutableItem(
        publicKey: pub,
        salt: Uint8List.fromList(utf8.encode('foobar')),
        seq: 1,
        value: value,
        signature: h('6834284b6b24c3204eb2fea824d82f88883a3d95e8b4a21b8c0ded553d17d17d'
            'df9a8a7104b1258f30bed3787e6cb896fca78c58f8e03b5f18f14951a87d9a08'),
      );
      expect(await DhtClient.verify(withSalt), isTrue);
      final noSalt = MutableItem(
        publicKey: pub,
        salt: Uint8List(0),
        seq: 1,
        value: value,
        signature: h('305ac8aeb6c9c151fa120f120ea2cfb923564e11552d06a5d856091e5e853cff'
            '1260d3f39e4999684aa92eb73ffd136e6f4f3ecbfda0ce53a1608ecd7ae21f01'),
      );
      expect(await DhtClient.verify(noSalt), isTrue);
      expect(hex.encode(DhtClient.targetFor(pub, const [])), '4a533d47ec9c7d95b1ad75f576cffc641853b750');
    });
  });

  group('setup code', () {
    test('round trip', () async {
      final id = await BridgeIdentity.generate();
      final code = BridgeSetupCode(
        publicKey: id.publicKey,
        token: id.token,
        certFingerprint: id.certFingerprint,
        lanHost: '192.168.1.114',
        lanPort: 47827,
      );
      final parsed = BridgeSetupCode.parse(code.encode());
      expect(parsed.publicKey, id.publicKey);
      expect(parsed.token, id.token);
      expect(parsed.certFingerprint, id.certFingerprint);
      expect(parsed.lanHost, '192.168.1.114');
      expect(parsed.lanPort, 47827);
      expect(code.encode().length, lessThan(200)); // small enough for a clean QR
    });

    test('rejects garbage', () {
      expect(() => BridgeSetupCode.parse('hello'), throwsFormatException);
      expect(() => BridgeSetupCode.parse('codiebridge:1?k=abc'), throwsFormatException);
    });
  });

  group('address record', () {
    test('seals with the token and refuses others', () async {
      final token = List.generate(32, (i) => i);
      final a = BridgeAddress(ipv4: '70.1.2.3', ipv6: '2600::1', port: 47827, lanHost: '192.168.1.5', updated: DateTime(2026, 12, 12));
      final sealed = await AddressRecordCodec.seal(a, token);
      expect(utf8.decode(sealed, allowMalformed: true), isNot(contains('70.1.2.3')));
      final opened = await AddressRecordCodec.open(sealed, token);
      expect(opened?.ipv4, '70.1.2.3');
      expect(opened?.ipv6, '2600::1');
      expect(await AddressRecordCodec.open(sealed, List.filled(32, 9)), isNull);
    });
  });

  test('non-public IPv4 detection', () {
    for (final ip in ['10.0.0.1', '172.20.1.1', '192.168.1.1', '100.64.0.1', '100.127.255.255', '127.0.0.1']) {
      expect(isNonPublicIPv4(InternetAddress(ip)), isTrue, reason: ip);
    }
    for (final ip in ['1.1.1.1', '100.128.0.1', '172.32.0.1', '8.8.8.8']) {
      expect(isNonPublicIPv4(InternetAddress(ip)), isFalse, reason: ip);
    }
  });
}
