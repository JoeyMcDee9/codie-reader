import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart' as bu;
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';

/// Everything that identifies one bridge. Created once on first run and kept
/// on the PC; the phone learns [publicKey], [token] and [certFingerprint]
/// from the setup code.
class BridgeIdentity {
  BridgeIdentity({
    required this.ed25519Seed,
    required this.publicKey,
    required this.token,
    required this.certPem,
    required this.keyPem,
  });

  /// 32-byte seed of the DHT signing key.
  final Uint8List ed25519Seed;
  final Uint8List publicKey;

  /// 32 random bytes. The phone sends it with every request, and it also
  /// keys the encryption of the DHT address record.
  final Uint8List token;
  final String certPem;
  final String keyPem;

  /// SHA-256 of the certificate's DER bytes: what the phone pins.
  Uint8List get certFingerprint => certFingerprintOf(certPem);

  static Uint8List certFingerprintOf(String pem) =>
      Uint8List.fromList(sha256.convert(bu.CryptoUtils.getBytesFromPEMString(pem)).bytes);

  Future<SimpleKeyPair> keyPair() => Ed25519().newKeyPairFromSeed(ed25519Seed);

  SecurityContext securityContext() => SecurityContext()
    ..useCertificateChainBytes(utf8.encode(certPem))
    ..usePrivateKeyBytes(utf8.encode(keyPem));

  static Future<BridgeIdentity> generate() async {
    final rand = Random.secure();
    Uint8List bytes(int n) => Uint8List.fromList(List.generate(n, (_) => rand.nextInt(256)));
    final seed = bytes(32);
    final kp = await Ed25519().newKeyPairFromSeed(seed);
    final pub = Uint8List.fromList((await kp.extractPublicKey()).bytes);

    final ec = bu.CryptoUtils.generateEcKeyPair();
    final priv = ec.privateKey as bu.ECPrivateKey;
    final pubEc = ec.publicKey as bu.ECPublicKey;
    final csr = bu.X509Utils.generateEccCsrPem({'CN': 'codie-bridge'}, priv, pubEc);
    // The phone pins this exact certificate, so it never needs a hostname
    // match or a CA; a long lifetime avoids silent expiry.
    final cert = bu.X509Utils.generateSelfSignedCertificate(priv, csr, 3650);
    return BridgeIdentity(
      ed25519Seed: seed,
      publicKey: pub,
      token: bytes(32),
      certPem: cert,
      keyPem: bu.CryptoUtils.encodeEcPrivateKeyToPem(priv),
    );
  }

  Map<String, Object> toJson() => {
        'seed': base64Encode(ed25519Seed),
        'pub': base64Encode(publicKey),
        'token': base64Encode(token),
        'cert': certPem,
        'key': keyPem,
      };

  factory BridgeIdentity.fromJson(Map<String, dynamic> j) => BridgeIdentity(
        ed25519Seed: base64Decode(j['seed'] as String),
        publicKey: base64Decode(j['pub'] as String),
        token: base64Decode(j['token'] as String),
        certPem: j['cert'] as String,
        keyPem: j['key'] as String,
      );
}

/// What the phone needs to find and trust one bridge. Encoded as a short
/// URI for the QR code, e.g.
/// `codiebridge:1?k=<pubkey>&t=<token>&f=<cert sha256>&l=192.168.1.114:47827`
/// (binary fields base64url without padding).
class BridgeSetupCode {
  BridgeSetupCode({required this.publicKey, required this.token, required this.certFingerprint, this.lanHost, this.lanPort});
  final Uint8List publicKey;
  final Uint8List token;
  final Uint8List certFingerprint;

  /// The bridge's LAN address, tried first when the phone is on home Wi-Fi.
  final String? lanHost;
  final int? lanPort;

  static const scheme = 'codiebridge';

  static String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
  static Uint8List _unb64(String s) => base64Url.decode(base64Url.normalize(s));

  String encode() {
    final q = 'k=${_b64(publicKey)}&t=${_b64(token)}&f=${_b64(certFingerprint)}'
        '${lanHost == null ? '' : '&l=$lanHost:$lanPort'}';
    return '$scheme:1?$q';
  }

  /// Parses a scanned or pasted code; throws [FormatException] if invalid.
  static BridgeSetupCode parse(String input) {
    final s = input.trim();
    final prefix = '$scheme:1?';
    if (!s.startsWith(prefix)) throw const FormatException('Not a Codie bridge setup code');
    final q = Uri.splitQueryString(s.substring(prefix.length));
    Uint8List field(String name, int len) {
      final v = q[name];
      if (v == null) throw FormatException('Setup code is missing "$name"');
      final b = _unb64(v);
      if (b.length != len) throw FormatException('Setup code field "$name" is malformed');
      return b;
    }

    String? host;
    int? port;
    final l = q['l'];
    if (l != null) {
      final i = l.lastIndexOf(':');
      if (i > 0) {
        host = l.substring(0, i);
        port = int.tryParse(l.substring(i + 1));
      }
    }
    return BridgeSetupCode(
      publicKey: field('k', 32),
      token: field('t', 32),
      certFingerprint: field('f', 32),
      lanHost: host,
      lanPort: port,
    );
  }
}
