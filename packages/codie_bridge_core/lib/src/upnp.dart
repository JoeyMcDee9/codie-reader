import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import 'net_info.dart';

/// A router's WAN connection service found via SSDP (UPnP IGD v1/v2).
class UpnpGateway {
  UpnpGateway({required this.controlUrl, required this.serviceType, required this.localAddress, required this.friendlyName});
  final Uri controlUrl;
  final String serviceType;

  /// This PC's LAN address as seen on the route to the router.
  final InternetAddress localAddress;
  final String friendlyName;

  static const _wanServices = [
    'urn:schemas-upnp-org:service:WANIPConnection:2',
    'urn:schemas-upnp-org:service:WANIPConnection:1',
    'urn:schemas-upnp-org:service:WANPPPConnection:1',
  ];

  /// Searches the LAN for an Internet Gateway Device. Returns null if no
  /// router answers (UPnP disabled or unsupported).
  ///
  /// Besides the usual multicast search, asks each default gateway
  /// directly: on networks Windows marks "Public", the firewall drops
  /// replies to multicast but lets a direct reply through.
  static Future<UpnpGateway?> discover({Duration timeout = const Duration(seconds: 4)}) async {
    final gateways = await defaultGateways();
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final locations = <Uri>{};
    final sub = socket.listen((e) {
      if (e != RawSocketEvent.read) return;
      final dg = socket.receive();
      if (dg == null) return;
      final text = utf8.decode(dg.data, allowMalformed: true);
      final m = RegExp(r'^location:\s*(\S+)', caseSensitive: false, multiLine: true).firstMatch(text);
      if (m != null) {
        final uri = Uri.tryParse(m[1]!);
        if (uri != null) locations.add(uri);
      }
    });
    for (final st in ['urn:schemas-upnp-org:device:InternetGatewayDevice:2', 'urn:schemas-upnp-org:device:InternetGatewayDevice:1', ..._wanServices]) {
      final msg = 'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: $st\r\n\r\n';
      socket.send(utf8.encode(msg), InternetAddress('239.255.255.250'), 1900);
      for (final gw in gateways) {
        socket.send(utf8.encode(msg), gw, 1900);
      }
    }
    await Future<void>.delayed(timeout);
    await sub.cancel();
    socket.close();

    for (final loc in locations) {
      try {
        final gw = await _fromDescription(loc);
        if (gw != null) return gw;
      } catch (_) {}
    }
    return null;
  }

  static Future<UpnpGateway?> _fromDescription(Uri location) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(location);
      final res = await req.close().timeout(const Duration(seconds: 5));
      final body = await res.transform(utf8.decoder).join();
      final doc = XmlDocument.parse(body);
      final name = doc.findAllElements('friendlyName').firstOrNull?.innerText ?? 'router';
      final urlBase = doc.findAllElements('URLBase').firstOrNull?.innerText;
      final base = urlBase != null && urlBase.isNotEmpty ? Uri.parse(urlBase) : location;
      for (final type in _wanServices) {
        for (final svc in doc.findAllElements('service')) {
          if (svc.getElement('serviceType')?.innerText.trim() != type) continue;
          final ctl = svc.getElement('controlURL')?.innerText.trim();
          if (ctl == null) continue;
          final local = await _localAddressToward(InternetAddress(location.host), location.port);
          return UpnpGateway(controlUrl: base.resolve(ctl), serviceType: type, localAddress: local, friendlyName: name);
        }
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Which local interface routes to [host] (connect and read our end).
  static Future<InternetAddress> _localAddressToward(InternetAddress host, int port) async {
    final s = await Socket.connect(host, port, timeout: const Duration(seconds: 3));
    final addr = s.address;
    s.destroy();
    return addr;
  }

  Future<XmlDocument> _soap(String action, Map<String, Object> args) async {
    final argXml = args.entries.map((e) => '<${e.key}>${_esc(e.value.toString())}</${e.key}>').join();
    final envelope = '<?xml version="1.0"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
        '<s:Body><u:$action xmlns:u="$serviceType">$argXml</u:$action></s:Body></s:Envelope>';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.postUrl(controlUrl);
      req.headers
        ..set('Content-Type', 'text/xml; charset="utf-8"')
        ..set('SOAPAction', '"$serviceType#$action"');
      req.add(utf8.encode(envelope));
      final res = await req.close().timeout(const Duration(seconds: 6));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        final doc = XmlDocument.parse(body);
        final code = doc.findAllElements('errorCode').firstOrNull?.innerText;
        final desc = doc.findAllElements('errorDescription').firstOrNull?.innerText;
        throw UpnpException(action, int.tryParse(code ?? ''), desc ?? 'HTTP ${res.statusCode}');
      }
      return XmlDocument.parse(body);
    } on XmlException {
      throw UpnpException(action, null, 'Router sent an unreadable reply');
    } finally {
      client.close(force: true);
    }
  }

  static String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  /// The router's WAN address. If this is private or carrier-grade NAT
  /// (100.64.0.0/10), port forwarding can't make the PC reachable.
  Future<InternetAddress?> externalAddress() async {
    final doc = await _soap('GetExternalIPAddress', {});
    final ip = doc.findAllElements('NewExternalIPAddress').firstOrNull?.innerText.trim();
    return ip == null || ip.isEmpty ? null : InternetAddress.tryParse(ip);
  }

  /// Forwards external TCP [externalPort] to this PC's [internalPort].
  /// [leaseSeconds] 0 means permanent; some routers only accept 0, others
  /// reject it (error 725), so the caller retries.
  Future<void> addTcpMapping({required int externalPort, required int internalPort, required String description, int leaseSeconds = 3600}) async {
    Future<void> add(int lease) => _soap('AddPortMapping', {
          'NewRemoteHost': '',
          'NewExternalPort': externalPort,
          'NewProtocol': 'TCP',
          'NewInternalPort': internalPort,
          'NewInternalClient': localAddress.address,
          'NewEnabled': 1,
          'NewPortMappingDescription': description,
          'NewLeaseDuration': lease,
        });
    try {
      await add(leaseSeconds);
    } on UpnpException catch (e) {
      // 725 OnlyPermanentLeasesSupported.
      if (e.code == 725 && leaseSeconds != 0) {
        await add(0);
      } else {
        rethrow;
      }
    }
  }

  Future<void> deleteTcpMapping(int externalPort) async {
    await _soap('DeletePortMapping', {'NewRemoteHost': '', 'NewExternalPort': externalPort, 'NewProtocol': 'TCP'});
  }
}

class UpnpException implements Exception {
  UpnpException(this.action, this.code, this.message);
  final String action;
  final int? code;
  final String message;

  /// 718 ConflictInMappingEntry: the external port is taken by another PC.
  bool get isConflict => code == 718;

  @override
  String toString() => 'UPnP $action failed${code == null ? '' : ' ($code)'}: $message';
}

/// True for addresses that can't be reached from the internet: private
/// ranges, carrier-grade NAT, link-local, loopback.
bool isNonPublicIPv4(InternetAddress a) {
  if (a.type != InternetAddressType.IPv4) return false;
  final b = a.rawAddress;
  return b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 100 && b[1] >= 64 && b[1] <= 127) ||
      (b[0] == 169 && b[1] == 254) ||
      b[0] == 127 ||
      b[0] == 0;
}
