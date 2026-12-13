import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codie_bridge_core/codie_bridge_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Phone side of a Codie Bridge: finds the bridge PC and opens pinned,
/// token-authenticated connections to it.
///
/// Finding it: the bridge's home-network address first (fast, works on home
/// Wi-Fi), then the last internet address that worked, then a lookup of the
/// bridge's current address on the BitTorrent DHT (~20 s). The endpoint is
/// kept until a connection fails, then found again, which also covers moving
/// between Wi-Fi and mobile data.
class Code27BridgeLink {
  Code27BridgeLink(this.code, {this.prefs, this.useDht = true});

  final BridgeSetupCode code;
  final SharedPreferences? prefs;

  /// False: only the home-network and saved addresses are tried (tests).
  final bool useDht;
  Future<ResolvedBridge>? _endpoint;
  ResolvedBridge? _last;

  /// Progress lines from the last lookup, for the settings screen.
  void Function(String line)? onLog;

  /// How the current endpoint was found (home network, saved, DHT).
  ResolvedBridge? get current => _last;

  static const _cacheKey = 'bridgeAddressCache';

  String get _cacheId => base64Url.encode(code.publicKey);

  Future<BridgeAddress?> _loadCached() async {
    final raw = prefs?.getString(_cacheKey);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['bridge'] != _cacheId) return null;
      return BridgeAddress.fromJson(j['address'] as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveCached(BridgeAddress a) async {
    await prefs?.setString(_cacheKey, jsonEncode({'bridge': _cacheId, 'address': a.toJson()}));
  }

  BridgeResolver get _resolver => BridgeResolver(code, loadCached: _loadCached, saveCached: _saveCached, useDht: useDht);

  /// The bridge's base URL (https://host:port), finding it if needed.
  Future<ResolvedBridge> endpoint() {
    return _endpoint ??= _find().then((r) {
      _last = r;
      return r;
    }, onError: (Object e) {
      _endpoint = null; // try again next time
      throw e;
    });
  }

  Future<ResolvedBridge> _find() async {
    final r = await _resolver.resolve(log: onLog);
    if (r == null) {
      throw const BridgeUnreachable(
        "Can't reach the bridge. Check that the bridge PC is on and Codie Bridge is running.",
      );
    }
    // At home the LAN address is used, and nothing has been looked up yet.
    // Fetch the internet address in the background so leaving home doesn't
    // start with a 20-second lookup.
    if (useDht && r.source == EndpointSource.lan && await _loadCached() == null) {
      unawaited(_warmCache());
    }
    return r;
  }

  Future<void> _warmCache() async {
    final dht = DhtClient();
    try {
      final a = await AddressRecordCodec.lookup(dht, code.publicKey, code.token);
      if (a != null) await _saveCached(a);
    } catch (_) {
    } finally {
      dht.close();
    }
  }

  /// Forget the current endpoint (after a connection failure).
  void invalidate() {
    _endpoint = null;
    _last = null;
  }

  Map<String, String> get headers => bridgeHeaders(code);

  HttpClient httpClient() => pinnedHttpClient(code.certFingerprint);

  WebSocketChannel connectWebSocket(Uri uri, Map<String, String> extraHeaders) => IOWebSocketChannel.connect(
        uri,
        headers: {...extraHeaders, ...headers},
        connectTimeout: const Duration(seconds: 10),
        customClient: httpClient(),
      );
}

class BridgeUnreachable implements Exception {
  const BridgeUnreachable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Stores the scanned setup code. It contains the bridge's access token, so
/// it lives in secure storage like the pairing credentials.
class BridgeCodeStore {
  BridgeCodeStore(this._secure);
  final FlutterSecureStorage _secure;
  static const _key = 'bridge_setup_code';

  Future<BridgeSetupCode?> load() async {
    final raw = await _secure.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return BridgeSetupCode.parse(raw);
    } on FormatException {
      return null;
    }
  }

  Future<void> save(BridgeSetupCode c) => _secure.write(key: _key, value: c.encode());
  Future<void> clear() => _secure.delete(key: _key);
}

final bridgeCodeStoreProvider = Provider<BridgeCodeStore>((ref) => BridgeCodeStore(const FlutterSecureStorage()));

/// Loaded before runApp and overridden in main().
final initialBridgeCodeProvider = Provider<BridgeSetupCode?>((ref) => null);

/// Overridden in main() so the address cache survives restarts.
final sharedPrefsProvider = Provider<SharedPreferences?>((ref) => null);

class BridgeCodeNotifier extends Notifier<BridgeSetupCode?> {
  @override
  BridgeSetupCode? build() => ref.watch(initialBridgeCodeProvider);

  Future<void> set(BridgeSetupCode c) async {
    await ref.read(bridgeCodeStoreProvider).save(c);
    state = c;
  }

  Future<void> clear() async {
    await ref.read(bridgeCodeStoreProvider).clear();
    state = null;
  }
}

final bridgeCodeProvider = NotifierProvider<BridgeCodeNotifier, BridgeSetupCode?>(BridgeCodeNotifier.new);

/// One link per setup code, shared by everything that talks to CODE27, so
/// the endpoint is found once.
final bridgeLinkProvider = Provider<Code27BridgeLink?>((ref) {
  final code = ref.watch(bridgeCodeProvider);
  if (code == null) return null;
  return Code27BridgeLink(code, prefs: ref.watch(sharedPrefsProvider));
});
