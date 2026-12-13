import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'address_record.dart';
import 'bridge_client.dart';
import 'dht.dart';
import 'identity.dart';
import 'net_info.dart';
import 'proxy.dart';
import 'upnp.dart';

const defaultBridgePort = 47827;

/// Persistent bridge settings, stored as JSON next to the identity.
class BridgeConfig {
  BridgeConfig({required this.identity, this.deviceUrl, this.port = defaultBridgePort});
  final BridgeIdentity identity;
  String? deviceUrl;
  int port;

  Map<String, Object?> toJson() => {'identity': identity.toJson(), 'device': deviceUrl, 'port': port};

  factory BridgeConfig.fromJson(Map<String, dynamic> j) => BridgeConfig(
        identity: BridgeIdentity.fromJson(j['identity'] as Map<String, dynamic>),
        deviceUrl: j['device'] as String?,
        port: (j['port'] as int?) ?? defaultBridgePort,
      );

  /// Loads [file], creating a new identity on first run.
  static Future<BridgeConfig> loadOrCreate(File file) async {
    if (await file.exists()) {
      return BridgeConfig.fromJson(jsonDecode(await file.readAsString()) as Map<String, dynamic>);
    }
    final c = BridgeConfig(identity: await BridgeIdentity.generate());
    await c.save(file);
    return c;
  }

  Future<void> save(File file) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(toJson()));
    await tmp.rename(file.path);
  }
}

enum CheckState { unknown, working, ok, failed }

/// How outside connections can reach this bridge.
enum Reachability {
  /// Still checking.
  checking,

  /// The router opened the port automatically.
  upnp,

  /// UPnP is unavailable, but a port forward set up by hand was confirmed
  /// working (the bridge reached itself through the public address).
  manualForwarded,

  /// UPnP is unavailable; the user must forward the port by hand (or has).
  manualForward,

  /// The router's own WAN address isn't public (carrier-grade NAT or a second
  /// router): port forwarding on this router can't help. Only IPv6 may work.
  behindCgnat,
}

class BridgeStatus {
  CheckState device = CheckState.unknown;
  String? deviceUrl;
  String? deviceError;

  CheckState proxy = CheckState.unknown;
  int? port;
  String? proxyError;

  CheckState upnp = CheckState.unknown;
  String? routerName;
  String? upnpError;

  /// Self-test of a hand-made port forward (only run when UPnP fails).
  CheckState portForward = CheckState.unknown;

  String? lanIp;
  String? publicIpv4;
  String? routerWanIp;
  String? ipv6;
  Reachability reachability = Reachability.checking;

  CheckState dht = CheckState.unknown;
  DateTime? publishedAt;
  int publishedNodes = 0;
  String? dhtError;
}

/// Runs the bridge: proxy + UPnP + DHT publishing, refreshed periodically.
class BridgeService {
  BridgeService(this.config, this.configFile);

  final BridgeConfig config;
  final File configFile;
  final status = BridgeStatus();
  final _changes = StreamController<BridgeStatus>.broadcast();
  final _log = StreamController<ProxyEvent>.broadcast();
  BridgeProxy? _proxy;
  UpnpGateway? _gateway;
  Timer? _timer;
  BridgeAddress? _lastPublished;
  bool _refreshing = false;
  bool _running = false;

  /// Fires whenever [status] changes.
  Stream<BridgeStatus> get changes => _changes.stream;
  Stream<ProxyEvent> get log => _log.stream;
  bool get running => _running;

  static const refreshInterval = Duration(minutes: 5);

  /// DHT nodes drop items after about 2 h; republish well before.
  static const republishInterval = Duration(minutes: 30);

  void _emit() {
    if (!_changes.isClosed) _changes.add(status);
  }

  void _note(String m, {bool error = false}) {
    if (!_log.isClosed) _log.add(ProxyEvent(m, isError: error));
  }

  BridgeSetupCode setupCode() => BridgeSetupCode(
        publicKey: config.identity.publicKey,
        token: config.identity.token,
        certFingerprint: config.identity.certFingerprint,
        lanHost: status.lanIp,
        lanPort: config.port,
      );

  Future<void> start() async {
    if (_running) return;
    _running = true;
    await _startProxy();
    await _checkDevice();
    unawaited(refresh(forcePublish: true));
    _timer = Timer.periodic(refreshInterval, (_) => refresh());
  }

  Future<void> stop() async {
    _running = false;
    _timer?.cancel();
    _timer = null;
    final gw = _gateway;
    if (gw != null) {
      try {
        await gw.deleteTcpMapping(config.port);
      } catch (_) {}
    }
    await _proxy?.stop();
    _proxy?.dispose();
    _proxy = null;
    status.proxy = CheckState.unknown;
    _emit();
  }

  void dispose() {
    stop();
    _changes.close();
    _log.close();
  }

  Future<void> setDeviceUrl(String url) async {
    config.deviceUrl = url;
    await config.save(configFile);
    _proxy?.deviceBaseUri = Uri.parse(url);
    await _checkDevice();
  }

  Future<List<DiscoveredDevice>> findDevices() => discoverCode27();

  Future<void> _startProxy() async {
    status.proxy = CheckState.working;
    _emit();
    try {
      final p = BridgeProxy(
        deviceBaseUri: Uri.parse(config.deviceUrl ?? 'http://127.0.0.1:8081'),
        token: config.identity.token,
        context: config.identity.securityContext(),
      );
      await p.start(config.port);
      p.events.listen((e) {
        if (!_log.isClosed) _log.add(e);
      });
      _proxy = p;
      status
        ..proxy = CheckState.ok
        ..port = config.port
        ..proxyError = null;
    } catch (e) {
      status
        ..proxy = CheckState.failed
        ..proxyError = e is SocketException && e.osError?.errorCode == 10048
            ? 'Port ${config.port} is already in use by another program.'
            : '$e';
    }
    _emit();
  }

  /// Checks that the CODE27 answers, discovering it if none is configured.
  Future<void> _checkDevice() async {
    status.device = CheckState.working;
    _emit();
    if (config.deviceUrl == null) {
      final found = await discoverCode27();
      if (found.isNotEmpty) {
        config.deviceUrl = found.first.baseUri.toString();
        await config.save(configFile);
        _proxy?.deviceBaseUri = found.first.baseUri;
        _note('Found CODE27 at ${config.deviceUrl}');
      }
    }
    status.deviceUrl = config.deviceUrl;
    if (config.deviceUrl == null) {
      status
        ..device = CheckState.failed
        ..deviceError = 'No CODE27 found on this network. Enter its address.';
      _emit();
      return;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(Uri.parse('${config.deviceUrl}/v1/api/auth/bootstrap'));
      final res = await req.close().timeout(const Duration(seconds: 5));
      await res.drain<void>();
      status
        ..device = res.statusCode == 200 ? CheckState.ok : CheckState.failed
        ..deviceError = res.statusCode == 200 ? null : 'CODE27 answered HTTP ${res.statusCode}.';
    } catch (e) {
      status
        ..device = CheckState.failed
        ..deviceError = "Can't reach CODE27 at ${config.deviceUrl}.";
    } finally {
      client.close(force: true);
    }
    _emit();
    final host = InternetAddress.tryParse(Uri.parse(config.deviceUrl!).host);
    if (host != null) {
      status.lanIp = (await localAddressToward(host))?.address;
      _emit();
    }
  }

  /// Renews the port mapping, re-checks addresses and republishes to the
  /// DHT when something changed or the record is getting old.
  Future<void> refresh({bool forcePublish = false}) async {
    if (_refreshing || !_running) return;
    _refreshing = true;
    try {
      await _refreshUpnp();
      status.ipv6 = (await globalIPv6())?.address;
      if (status.lanIp == null) {
        final gws = await defaultGateways();
        if (gws.isNotEmpty) status.lanIp = (await localAddressToward(gws.first))?.address;
      }
      _emit();
      await _publish(force: forcePublish);
      if (status.upnp != CheckState.ok) await _checkManualForward();
      _updateReachability();
    } finally {
      _refreshing = false;
      _emit();
    }
  }

  Future<void> _refreshUpnp() async {
    status.upnp = CheckState.working;
    _emit();
    try {
      _gateway ??= await UpnpGateway.discover();
      final gw = _gateway;
      if (gw == null) {
        status
          ..upnp = CheckState.failed
          ..upnpError = 'The router did not answer UPnP requests.';
        return;
      }
      status.routerName = gw.friendlyName;
      status.lanIp = gw.localAddress.address;
      status.routerWanIp = (await gw.externalAddress())?.address;
      await gw.addTcpMapping(externalPort: config.port, internalPort: config.port, description: 'Codie bridge', leaseSeconds: 7200);
      status
        ..upnp = CheckState.ok
        ..upnpError = null;
    } on UpnpException catch (e) {
      status
        ..upnp = CheckState.failed
        ..upnpError = e.isConflict ? 'Another device already uses port ${config.port} on the router.' : e.toString();
    } catch (e) {
      _gateway = null; // rediscover next time
      status
        ..upnp = CheckState.failed
        ..upnpError = '$e';
    }
  }

  Future<void> _publish({bool force = false}) async {
    final last = _lastPublished;
    final addr = BridgeAddress(
      ipv4: status.publicIpv4 ?? status.routerWanIp,
      ipv6: status.ipv6,
      port: config.port,
      lanHost: status.lanIp,
      updated: DateTime.now(),
    );
    final changed = last == null ||
        last.ipv4 != addr.ipv4 ||
        last.ipv6 != addr.ipv6 ||
        last.lanHost != addr.lanHost ||
        DateTime.now().difference(last.updated) > republishInterval;
    if (!force && !changed) return;

    status.dht = CheckState.working;
    _emit();
    final dht = DhtClient();
    try {
      final kp = await config.identity.keyPair();
      var res = await AddressRecordCodec.publish(dht, kp, config.identity.token, addr);
      // The DHT tells us our public IPv4; if it differs from what we just
      // published (no UPnP, or first run), publish again with it.
      final seen = res.externalIp?.address;
      if (seen != null && seen != addr.ipv4) {
        status.publicIpv4 = seen;
        final fixed = BridgeAddress(
          ipv4: seen,
          ipv6: addr.ipv6,
          port: addr.port,
          lanHost: addr.lanHost,
          updated: DateTime.now().add(const Duration(seconds: 1)),
        );
        res = await AddressRecordCodec.publish(dht, kp, config.identity.token, fixed);
        _lastPublished = fixed;
      } else {
        if (seen != null) status.publicIpv4 = seen;
        _lastPublished = addr;
      }
      status
        ..dht = res.value > 0 ? CheckState.ok : CheckState.failed
        ..publishedAt = DateTime.now()
        ..publishedNodes = res.value
        ..dhtError = res.value > 0 ? null : 'No DHT nodes accepted the address (is UDP blocked?).';
      _note('Published address to ${res.value} DHT nodes');
    } catch (e) {
      status
        ..dht = CheckState.failed
        ..dhtError = '$e';
    } finally {
      dht.close();
    }
  }

  /// Connects to this bridge through the router's public address. Success
  /// proves a port forward to this PC exists. Connecting to your own public
  /// address from inside ("hairpin") is flaky on some routers and missing on
  /// others, so it tries several times, and a failure only means "couldn't
  /// confirm", not "broken".
  Future<void> _checkManualForward() async {
    final ip = status.publicIpv4 ?? status.routerWanIp;
    if (ip == null) {
      status.portForward = CheckState.unknown;
      return;
    }
    status.portForward = CheckState.working;
    _emit();
    final resolver = BridgeResolver(setupCode());
    final uri = BridgeResolver.endpointUri(ip, config.port);
    for (var i = 0; i < 8; i++) {
      if (!_running) return;
      if (await resolver.ping(uri, timeout: const Duration(seconds: 3))) {
        if (status.portForward != CheckState.ok) _note('Port forward confirmed: $ip:${config.port} reaches this bridge');
        status.portForward = CheckState.ok;
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    status.portForward = CheckState.failed;
    _note("Couldn't confirm the port forward from inside the network", error: true);
  }

  void _updateReachability() {
    final wan = status.routerWanIp;
    final pub = status.publicIpv4;
    if (wan != null && (isNonPublicIPv4(InternetAddress(wan)) || (pub != null && pub != wan))) {
      status.reachability = Reachability.behindCgnat;
    } else if (status.upnp == CheckState.ok) {
      status.reachability = Reachability.upnp;
    } else if (status.portForward == CheckState.ok) {
      status.reachability = Reachability.manualForwarded;
    } else if (status.upnp == CheckState.failed) {
      status.reachability = Reachability.manualForward;
    } else {
      status.reachability = Reachability.checking;
    }
  }
}
