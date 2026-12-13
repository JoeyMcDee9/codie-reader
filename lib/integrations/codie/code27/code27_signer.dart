import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'code27_credentials.dart';

/// Values for the X-Local-Payload-Mode header.
///
/// The spec names the modes (JSON, empty body, multipart, gzip-stream,
/// zstd-stream) but only spells out the literal strings for the compressed
/// ones. The JSON/empty/multipart literals below follow that naming. If the
/// device answers PAYLOAD_MODE_MISMATCH, adjust them here; nothing else
/// needs to change.
class PayloadMode {
  static const json = 'json';
  static const empty = 'empty';
  static const multipart = 'multipart';
}

/// Implements the CODE27 "LocalHMAC" signing contract:
///
///   canonical = METHOD|PATH|TIMESTAMP|NONCE|PAYLOAD_MODE|BODY_HASH|USER_ID
///   X-Local-Sig = hex(HMAC-SHA256(utf8(local_secret), utf8(canonical)))
///
/// PATH is the URL-decoded request path without the query string.
/// TIMESTAMP is Unix seconds (±300 s tolerance). NONCE is fresh per request.
class Code27Signer {
  Code27Signer(this.credentials, {DateTime Function()? clock, Random? random})
      : _clock = clock ?? DateTime.now,
        _random = random ?? Random.secure();

  final Code27Credentials credentials;
  final DateTime Function() _clock;
  final Random _random;

  static final String emptyBodyHash = sha256.convert(const <int>[]).toString();

  static String bodyHash(List<int> bytes) => sha256.convert(bytes).toString();

  static String canonicalString({
    required String method,
    required String path,
    required String timestamp,
    required String nonce,
    required String payloadMode,
    required String bodyHash,
    required String userId,
  }) =>
      [method.toUpperCase(), path, timestamp, nonce, payloadMode, bodyHash, userId].join('|');

  String sign(String canonical) =>
      Hmac(sha256, utf8.encode(credentials.localSecret)).convert(utf8.encode(canonical)).toString();

  String newNonce() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(32, (_) => chars[_random.nextInt(chars.length)]).join();
  }

  /// Signed headers for one request. [path] is the full request path
  /// (e.g. /v1/api/data/user/slot), URL-decoded, without the query string.
  Map<String, String> headersFor({
    required String method,
    required String path,
    required String payloadMode,
    required List<int> body,
  }) {
    final timestamp = (_clock().millisecondsSinceEpoch ~/ 1000).toString();
    final nonce = newNonce();
    final hash = body.isEmpty ? emptyBodyHash : bodyHash(body);
    final canonical = canonicalString(
      method: method,
      path: Uri.decodeFull(path),
      timestamp: timestamp,
      nonce: nonce,
      payloadMode: payloadMode,
      bodyHash: hash,
      userId: credentials.userId,
    );
    return {
      'X-Local-Timestamp': timestamp,
      'X-Local-Nonce': nonce,
      'X-Local-Payload-Mode': payloadMode,
      'X-Local-Body-Hash': hash,
      'X-Local-User-Id': credentials.userId,
      if (credentials.sessionId.isNotEmpty) 'X-Local-Session-Id': credentials.sessionId,
      'X-Local-Sig': sign(canonical),
    };
  }
}
