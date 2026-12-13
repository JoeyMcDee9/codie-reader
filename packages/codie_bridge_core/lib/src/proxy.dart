import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Header the phone sends on every request to the bridge.
const bridgeTokenHeader = 'x-codie-bridge-token';

/// Only these device paths are forwarded.
const _allowedPrefixes = ['/v1/api/', '/v1/ws/'];

const _hopByHop = {
  'connection',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'host',
  'content-length',
  bridgeTokenHeader,
};

/// One line of proxy activity for the bridge UI's log.
class ProxyEvent {
  ProxyEvent(this.message, {this.isError = false}) : time = DateTime.now();
  final String message;
  final bool isError;
  final DateTime time;
}

/// HTTPS server that relays authenticated requests to the CODE27.
///
/// The phone signs its CODE27 requests itself (LocalHMAC covers method,
/// path, body and user, not the host), so the bridge forwards them
/// unchanged and never holds the device credentials.
class BridgeProxy {
  BridgeProxy({required this.deviceBaseUri, required List<int> token, required SecurityContext context})
      : _token = base64Url.encode(token).replaceAll('=', ''),
        _context = context;

  /// e.g. http://192.168.1.242:8081
  Uri deviceBaseUri;
  final String _token;
  final SecurityContext _context;
  HttpServer? _server;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  final _events = StreamController<ProxyEvent>.broadcast();
  int _activeSockets = 0;

  Stream<ProxyEvent> get events => _events.stream;
  int? get port => _server?.port;
  int get activeSockets => _activeSockets;

  /// Listens on all IPv4 and IPv6 interfaces.
  Future<void> start(int port) async {
    _server = await HttpServer.bindSecure(InternetAddress.anyIPv6, port, _context, v6Only: false);
    _server!.listen(_handle, onError: (Object e) => _log('Server error: $e', error: true));
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  void dispose() {
    stop();
    _client.close(force: true);
    _events.close();
  }

  void _log(String m, {bool error = false}) {
    if (!_events.isClosed) _events.add(ProxyEvent(m, isError: error));
  }

  bool _authorized(HttpRequest req) {
    final got = req.headers.value(bridgeTokenHeader) ?? '';
    // Constant-time comparison.
    if (got.length != _token.length) return false;
    var diff = 0;
    for (var i = 0; i < got.length; i++) {
      diff |= got.codeUnitAt(i) ^ _token.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final from = req.connectionInfo?.remoteAddress.address ?? '?';
    try {
      if (!_authorized(req)) {
        _log('Rejected request from $from (wrong or missing token)', error: true);
        res.statusCode = HttpStatus.unauthorized;
        await res.close();
        return;
      }
      final path = req.uri.path;
      if (path == '/bridge/ping') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'ok': true, 'device': deviceBaseUri.toString(), 'from': from}));
        await res.close();
        return;
      }
      if (!_allowedPrefixes.any(path.startsWith)) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        await _relayWebSocket(req);
      } else {
        await _relayHttp(req);
      }
    } catch (e) {
      _log('${req.method} ${req.uri.path} failed: $e', error: true);
      try {
        res.statusCode = HttpStatus.badGateway;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'success': false, 'code': 'BRIDGE_DEVICE_UNREACHABLE', 'message': 'The bridge could not reach CODE27.'}));
        await res.close();
      } catch (_) {}
    }
  }

  Uri _target(Uri incoming, {bool ws = false}) => deviceBaseUri.replace(
        scheme: ws ? (deviceBaseUri.scheme == 'https' ? 'wss' : 'ws') : deviceBaseUri.scheme,
        path: incoming.path,
        query: incoming.hasQuery ? incoming.query : null,
      );

  Future<void> _relayHttp(HttpRequest req) async {
    final up = await _client.openUrl(req.method, _target(req.uri));
    req.headers.forEach((name, values) {
      if (_hopByHop.contains(name.toLowerCase())) return;
      for (final v in values) {
        up.headers.add(name, v, preserveHeaderCase: true);
      }
    });
    up.followRedirects = false;
    await up.addStream(req);
    final down = await up.close();
    final res = req.response;
    res.statusCode = down.statusCode;
    down.headers.forEach((name, values) {
      if (_hopByHop.contains(name.toLowerCase())) return;
      for (final v in values) {
        res.headers.add(name, v);
      }
    });
    await res.addStream(down);
    await res.close();
    // The app polls status every couple of seconds; logging every successful
    // read would bury what matters (writes, errors, voice streams).
    if (req.method != 'GET' || down.statusCode >= 300) {
      _log('${req.method} ${req.uri.path} → ${down.statusCode}', error: down.statusCode >= 400);
    }
  }

  Future<void> _relayWebSocket(HttpRequest req) async {
    // CODE27 authenticates WebSocket upgrades with query parameters, which
    // pass through unchanged in the URL.
    final WebSocket upstream;
    try {
      upstream = await WebSocket.connect(_target(req.uri, ws: true).toString()).timeout(const Duration(seconds: 8));
    } catch (e) {
      _log('WebSocket ${req.uri.path}: CODE27 refused or did not answer ($e)', error: true);
      rethrow;
    }
    final client = await WebSocketTransformer.upgrade(req);
    _activeSockets++;
    _log('WebSocket ${req.uri.path} opened');
    var closed = false;
    var down = 0, downBytes = 0, up = 0;
    void closeBoth(String who, int? code, String? reason) {
      if (closed) return;
      closed = true;
      _activeSockets--;
      // Reserved codes (1005 no status, 1006 abnormal, ...) can't be sent.
      final c = code != null && (code == 1000 || (code >= 1001 && code <= 1003) || (code >= 1007 && code <= 1014) || (code >= 3000 && code <= 4999)) ? code : null;
      client.close(c, c == null ? null : reason);
      upstream.close(c, c == null ? null : reason);
      _log('WebSocket ${req.uri.path} closed by $who (${code ?? 'no code'}${reason == null || reason.isEmpty ? '' : ': $reason'}); '
          'relayed $down messages ($downBytes bytes) to the phone, $up to CODE27',
          error: code != null && code != 1000);
    }

    upstream.listen((m) {
      down++;
      downBytes += m is String ? m.length : (m as List<int>).length;
      client.add(m);
    }, onDone: () => closeBoth('CODE27', upstream.closeCode, upstream.closeReason),
        onError: (Object e) => closeBoth('CODE27 (error: $e)', 1011, 'device error'));
    client.listen((m) {
      up++;
      upstream.add(m);
    }, onDone: () => closeBoth('the phone', client.closeCode, client.closeReason),
        onError: (Object e) => closeBoth('the phone (error: $e)', 1011, 'client error'));
  }
}
