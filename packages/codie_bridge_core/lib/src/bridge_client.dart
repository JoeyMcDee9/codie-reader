import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'address_record.dart';
import 'dht.dart';
import 'identity.dart';
import 'proxy.dart' show bridgeTokenHeader;

/// An HttpClient that trusts exactly one certificate: the bridge's, by
/// SHA-256 fingerprint. Ordinary CA trust is not used, so a different
/// certificate fails even if a CA signed it.
HttpClient pinnedHttpClient(Uint8List fingerprint) {
  final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
    ..connectionTimeout = const Duration(seconds: 6);
  client.badCertificateCallback = (cert, host, port) => _same(sha256.convert(cert.der).bytes, fingerprint);
  return client;
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}

/// The token header value for [code].
String bridgeTokenValue(BridgeSetupCode code) => base64Url.encode(code.token).replaceAll('=', '');

Map<String, String> bridgeHeaders(BridgeSetupCode code) => {bridgeTokenHeader: bridgeTokenValue(code)};

/// Where a connection attempt came from, for the settings screen.
enum EndpointSource { lan, cached, dht }

class ResolvedBridge {
  ResolvedBridge(this.baseUri, this.source);

  /// e.g. https://[2001:db8::1]:47827 or https://203.0.113.7:47827
  final Uri baseUri;
  final EndpointSource source;
}

/// Finds a reachable endpoint for a bridge: LAN address first (fast at
/// home), then the last address that worked, then a DHT lookup.
class BridgeResolver {
  BridgeResolver(this.code, {this.loadCached, this.saveCached, this.useDht = true});

  final BridgeSetupCode code;

  /// False skips the DHT lookup (tests, or when offline lookups are unwanted).
  final bool useDht;

  /// Persistence for the last DHT result, so most connections skip the
  /// ~20 s lookup.
  final Future<BridgeAddress?> Function()? loadCached;
  final Future<void> Function(BridgeAddress)? saveCached;

  static Uri endpointUri(String host, int port) =>
      Uri(scheme: 'https', host: host, port: port); // Uri brackets IPv6 hosts itself

  /// Returns true if [uri] is a bridge holding [code]'s certificate and
  /// accepting its token.
  Future<bool> ping(Uri uri, {Duration timeout = const Duration(seconds: 4)}) async {
    final client = pinnedHttpClient(code.certFingerprint)..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(uri.replace(path: '/bridge/ping'));
      bridgeHeaders(code).forEach(req.headers.set);
      final res = await req.close().timeout(timeout);
      await res.drain<void>();
      return res.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<ResolvedBridge?> _firstReachable(List<Uri> uris, EndpointSource source) async {
    if (uris.isEmpty) return null;
    final c = Completer<ResolvedBridge?>();
    var remaining = uris.length;
    for (final u in uris) {
      ping(u).then((ok) {
        remaining--;
        if (ok && !c.isCompleted) c.complete(ResolvedBridge(u, source));
        if (remaining == 0 && !c.isCompleted) c.complete(null);
      });
    }
    return c.future;
  }

  List<Uri> _uris(BridgeAddress a, {bool includeLan = true}) => [
        if (includeLan && a.lanHost != null) endpointUri(a.lanHost!, a.port),
        for (final (h, p) in a.publicEndpoints) endpointUri(h, p),
      ];

  /// [log] receives progress lines for the UI.
  Future<ResolvedBridge?> resolve({void Function(String)? log}) async {
    final lan = code.lanHost;
    if (lan != null) {
      log?.call('Trying the home network address…');
      final r = await _firstReachable([endpointUri(lan, code.lanPort ?? 47827)], EndpointSource.lan);
      if (r != null) return r;
    }
    final cached = await loadCached?.call();
    if (cached != null) {
      log?.call('Trying the last known address…');
      final r = await _firstReachable(_uris(cached), EndpointSource.cached);
      if (r != null) return r;
    }
    if (!useDht) return null;
    log?.call('Looking up the bridge on the DHT…');
    final dht = DhtClient();
    try {
      final addr = await AddressRecordCodec.lookup(dht, code.publicKey, code.token);
      if (addr == null) {
        log?.call('The bridge has not published an address (is the bridge PC on?).');
        return null;
      }
      await saveCached?.call(addr);
      log?.call('Found address from ${addr.updated.toLocal()}; connecting…');
      final r = await _firstReachable(_uris(addr), EndpointSource.dht);
      if (r == null) log?.call("Found the bridge's address but couldn't connect (router port not open?).");
      return r;
    } finally {
      dht.close();
    }
  }
}
