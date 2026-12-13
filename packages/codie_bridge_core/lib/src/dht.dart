import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';

import 'bencode.dart';

/// Well-known entry points into the BitTorrent mainline DHT. They are only
/// used to find the first peers; any one of them working is enough, and
/// after that the lookup talks to ordinary DHT nodes.
const defaultDhtBootstrap = <(String, int)>[
  ('router.bittorrent.com', 6881),
  ('dht.transmissionbt.com', 6881),
  ('router.utorrent.com', 6881),
  ('dht.libtorrent.org', 25401),
  ('dht.aelitis.com', 6881),
];

/// A BEP 44 mutable item as stored in the DHT.
class MutableItem {
  MutableItem({required this.publicKey, required this.salt, required this.seq, required this.value, required this.signature});
  final Uint8List publicKey; // 32 bytes, ed25519
  final Uint8List salt;
  final int seq;

  /// The bencoded value, exactly as signed.
  final Uint8List value;
  final Uint8List signature; // 64 bytes
}

/// Result of a DHT operation, with what the network told us about our own
/// public IPv4 address (BEP 42 "ip" field), useful for spotting
/// carrier-grade NAT.
class DhtResult<T> {
  DhtResult(this.value, {this.externalIp, this.respondingNodes = 0});
  final T value;
  final InternetAddress? externalIp;
  final int respondingNodes;
}

class _Node {
  _Node(this.id, this.address, this.port);
  final Uint8List id;
  final InternetAddress address;
  final int port;
  String get key => '${address.address}:$port';
}

/// Client-only (BEP 43 read-only) mainline DHT node supporting BEP 44
/// mutable get/put. IPv4 only.
class DhtClient {
  DhtClient({List<(String, int)> bootstrap = defaultDhtBootstrap, Duration queryTimeout = const Duration(seconds: 3)})
      : _bootstrap = bootstrap,
        _queryTimeout = queryTimeout;

  final List<(String, int)> _bootstrap;
  final Duration _queryTimeout;
  final _rand = Random.secure();
  late final Uint8List _nodeId = _randomBytes(20);
  RawDatagramSocket? _socket;
  final _pending = <String, Completer<Map<String, Object>>>{};
  int _tid = 0;
  final _ipVotes = <String, int>{};

  static final _ed = Ed25519();

  Uint8List _randomBytes(int n) => Uint8List.fromList(List.generate(n, (_) => _rand.nextInt(256)));

  Future<void> _open() async {
    if (_socket != null) return;
    final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final dg = s.receive();
      if (dg == null) return;
      _onDatagram(dg.data);
    });
    _socket = s;
  }

  void close() {
    _socket?.close();
    _socket = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(const SocketException('DHT client closed'));
    }
    _pending.clear();
  }

  void _onDatagram(Uint8List data) {
    Object msg;
    try {
      msg = Bencode.decode(data);
    } catch (_) {
      return;
    }
    if (msg is! Map<String, Object>) return;
    final t = msg['t'];
    if (t is! Uint8List) return;
    final key = String.fromCharCodes(t);
    final c = _pending.remove(key);
    if (c == null || c.isCompleted) return;
    final ip = msg['ip'];
    if (ip is Uint8List && ip.length >= 4) {
      final addr = InternetAddress.fromRawAddress(Uint8List.sublistView(ip, 0, 4)).address;
      _ipVotes[addr] = (_ipVotes[addr] ?? 0) + 1;
    }
    c.complete(msg);
  }

  /// Sends one query; completes with the response's `r` dict or null on
  /// timeout/error.
  Future<Map<String, Object>?> _query(InternetAddress addr, int port, String q, Map<String, Object> args) async {
    final tidBytes = Uint8List.fromList([(_tid >> 8) & 0xff, _tid & 0xff]);
    _tid = (_tid + 1) & 0xffff;
    final key = String.fromCharCodes(tidBytes);
    final c = Completer<Map<String, Object>>();
    _pending[key] = c;
    final msg = Bencode.encode({
      't': tidBytes,
      'y': 'q',
      'q': q,
      'ro': 1,
      'a': {'id': _nodeId, ...args},
    });
    try {
      _socket!.send(msg, addr, port);
      final res = await c.future.timeout(_queryTimeout);
      if (bstr(res['y']) != 'r') return null;
      final r = res['r'];
      return r is Map<String, Object> ? r : null;
    } catch (_) {
      return null;
    } finally {
      _pending.remove(key);
    }
  }

  static List<_Node> _parseNodes(Object? compact) {
    if (compact is! Uint8List) return const [];
    final out = <_Node>[];
    for (var i = 0; i + 26 <= compact.length; i += 26) {
      final id = Uint8List.fromList(compact.sublist(i, i + 20));
      final addr = InternetAddress.fromRawAddress(Uint8List.fromList(compact.sublist(i + 20, i + 24)));
      final port = (compact[i + 24] << 8) | compact[i + 25];
      if (port == 0) continue;
      out.add(_Node(id, addr, port));
    }
    return out;
  }

  static int _cmpDistance(Uint8List a, Uint8List b, Uint8List target) {
    for (var i = 0; i < 20; i++) {
      final da = a[i] ^ target[i];
      final db = b[i] ^ target[i];
      if (da != db) return da - db;
    }
    return 0;
  }

  Future<List<_Node>> _bootstrapNodes() async {
    final nodes = <_Node>[];
    for (final (host, port) in _bootstrap) {
      try {
        final addrs = await InternetAddress.lookup(host, type: InternetAddressType.IPv4).timeout(const Duration(seconds: 4));
        for (final a in addrs.take(2)) {
          nodes.add(_Node(Uint8List(20), a, port));
        }
      } catch (_) {}
    }
    return nodes;
  }

  /// Iterative Kademlia lookup toward [target] using `get` queries.
  /// Returns the closest responding nodes (with their write tokens) and every
  /// response that carried a value.
  Future<_LookupResult> _lookup(Uint8List target, {int k = 12, int alpha = 8, Duration budget = const Duration(seconds: 20)}) async {
    await _open();
    final deadline = DateTime.now().add(budget);
    final seen = <String>{};
    final candidates = <_Node>[];
    final responded = <_Node>[];
    final tokens = <String, Uint8List>{};
    final values = <Map<String, Object>>[];

    void addCandidates(Iterable<_Node> nodes) {
      for (final n in nodes) {
        if (seen.add(n.key)) candidates.add(n);
      }
      candidates.sort((a, b) => _cmpDistance(a.id, b.id, target));
    }

    addCandidates(await _bootstrapNodes());

    while (DateTime.now().isBefore(deadline)) {
      responded.sort((a, b) => _cmpDistance(a.id, b.id, target));
      // Stop once the k closest known responders are all closer than any
      // unqueried candidate.
      final pending = candidates.where((c) {
        if (responded.length < k) return true;
        return _cmpDistance(c.id, responded[k - 1].id, target) < 0;
      }).take(alpha).toList();
      if (pending.isEmpty) break;
      candidates.removeWhere(pending.contains);
      final results = await Future.wait(pending.map((n) => _query(n.address, n.port, 'get', {'target': target})));
      for (var i = 0; i < pending.length; i++) {
        final r = results[i];
        if (r == null) continue;
        final id = r['id'];
        if (id is! Uint8List || id.length != 20) continue;
        final node = _Node(Uint8List.fromList(id), pending[i].address, pending[i].port);
        responded.add(node);
        final tok = r['token'];
        if (tok is Uint8List) tokens[node.key] = Uint8List.fromList(tok);
        if (r.containsKey('v')) values.add(r);
        addCandidates(_parseNodes(r['nodes']));
      }
    }
    responded.sort((a, b) => _cmpDistance(a.id, b.id, target));
    return _LookupResult(responded.take(k).toList(), tokens, values);
  }

  InternetAddress? get _votedIp {
    if (_ipVotes.isEmpty) return null;
    final best = _ipVotes.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return best.value >= 2 ? InternetAddress(best.key) : null;
  }

  static Uint8List targetFor(List<int> publicKey, List<int> salt) =>
      Uint8List.fromList(sha1.convert([...publicKey, ...salt]).bytes);

  /// The exact byte string BEP 44 signs.
  static Uint8List signedBytes(List<int> salt, int seq, List<int> bencodedValue) {
    final b = BytesBuilder();
    if (salt.isNotEmpty) {
      b.add('4:salt${salt.length}:'.codeUnits);
      b.add(salt);
    }
    b.add('3:seqi${seq}e1:v'.codeUnits);
    b.add(bencodedValue);
    return b.takeBytes();
  }

  static Future<bool> verify(MutableItem item) async {
    if (item.publicKey.length != 32 || item.signature.length != 64) return false;
    return _ed.verify(
      signedBytes(item.salt, item.seq, item.value),
      signature: Signature(item.signature, publicKey: SimplePublicKey(item.publicKey, type: KeyPairType.ed25519)),
    );
  }

  /// Finds the newest validly signed item for ([publicKey], [salt]).
  Future<DhtResult<MutableItem?>> getMutable(Uint8List publicKey, Uint8List salt) async {
    final target = targetFor(publicKey, salt);
    final res = await _lookup(target);
    MutableItem? best;
    for (final r in res.values) {
      final k = r['k'], sig = r['sig'], seq = r['seq'], v = r['v'];
      if (k is! Uint8List || sig is! Uint8List || seq is! int || v == null) continue;
      if (!_bytesEqual(k, publicKey)) continue;
      final item = MutableItem(
        publicKey: publicKey,
        salt: salt,
        seq: seq,
        value: Bencode.encode(v),
        signature: Uint8List.fromList(sig),
      );
      if (best != null && best.seq >= seq) continue;
      if (await verify(item)) best = item;
    }
    return DhtResult(best, externalIp: _votedIp, respondingNodes: res.closest.length);
  }

  /// Stores [value] (any bencodable object, ≤ 1000 bytes encoded) under the
  /// key pair's public key and [salt]. Returns how many nodes accepted it.
  Future<DhtResult<int>> putMutable(SimpleKeyPair keyPair, Uint8List salt, Object value, {required int seq}) async {
    final pub = Uint8List.fromList((await keyPair.extractPublicKey()).bytes);
    final encoded = Bencode.encode(value);
    if (encoded.length > 1000) throw ArgumentError('DHT value too large (${encoded.length} bytes)');
    final sig = await _ed.sign(signedBytes(salt, seq, encoded), keyPair: keyPair);
    final target = targetFor(pub, salt);
    final res = await _lookup(target);
    var stored = 0;
    await Future.wait(res.closest.map((n) async {
      final token = res.tokens[n.key];
      if (token == null) return;
      final r = await _query(n.address, n.port, 'put', {
        'k': pub,
        if (salt.isNotEmpty) 'salt': salt,
        'seq': seq,
        'sig': Uint8List.fromList(sig.bytes),
        'token': token,
        'v': value,
      });
      if (r != null) stored++;
    }));
    return DhtResult(stored, externalIp: _votedIp, respondingNodes: res.closest.length);
  }
}

class _LookupResult {
  _LookupResult(this.closest, this.tokens, this.values);
  final List<_Node> closest;
  final Map<String, Uint8List> tokens;
  final List<Map<String, Object>> values;
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
