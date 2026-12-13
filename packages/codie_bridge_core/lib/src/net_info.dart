import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// IPv4 default gateways (routers) of this PC.
Future<List<InternetAddress>> defaultGateways() async {
  final out = <InternetAddress>[];
  try {
    if (Platform.isWindows) {
      final r = await Process.run('route', ['print', '-4', '0.0.0.0']);
      // Rows: "0.0.0.0  0.0.0.0  <gateway>  <interface>  <metric>"
      for (final m in RegExp(r'^\s*0\.0\.0\.0\s+0\.0\.0\.0\s+(\d+\.\d+\.\d+\.\d+)', multiLine: true).allMatches(r.stdout as String)) {
        out.add(InternetAddress(m[1]!));
      }
    } else if (Platform.isLinux) {
      for (final line in (await File('/proc/net/route').readAsLines()).skip(1)) {
        final f = line.trim().split(RegExp(r'\s+'));
        if (f.length > 2 && f[1] == '00000000') {
          final hex = int.parse(f[2], radix: 16); // little-endian
          out.add(InternetAddress('${hex & 0xff}.${(hex >> 8) & 0xff}.${(hex >> 16) & 0xff}.${(hex >> 24) & 0xff}'));
        }
      }
    } else if (Platform.isMacOS) {
      final r = await Process.run('route', ['-n', 'get', 'default']);
      final m = RegExp(r'gateway:\s*(\d+\.\d+\.\d+\.\d+)').firstMatch(r.stdout as String);
      if (m != null) out.add(InternetAddress(m[1]!));
    }
  } catch (_) {}
  return out;
}

/// This PC's globally routable IPv6 address, if it has one. Prefers a
/// stable (non-temporary) address so it stays valid between republishes.
Future<InternetAddress?> globalIPv6() async {
  final candidates = <InternetAddress>[];
  for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv6)) {
    final name = iface.name.toLowerCase();
    // Skip VPN adapters (Tailscale etc.): they aren't reachable from the
    // internet.
    if (name.contains('tailscale') || name.contains('wireguard') || name.contains('zerotier')) continue;
    for (final a in iface.addresses) {
      final b = a.rawAddress;
      // Global unicast is 2000::/3.
      if ((b[0] & 0xe0) == 0x20) candidates.add(a);
    }
  }
  if (candidates.isEmpty) return null;
  if (Platform.isWindows) {
    // Windows lists temporary (privacy) addresses too; ask which are stable.
    try {
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        "Get-NetIPAddress -AddressFamily IPv6 | Where-Object { \$_.SuffixOrigin -ne 'Random' -and \$_.AddressState -eq 'Preferred' } | ForEach-Object { \$_.IPAddress }",
      ]);
      final stable = LineSplitter.split(r.stdout as String).map((l) => l.trim()).toSet();
      for (final c in candidates) {
        if (stable.contains(c.address)) return c;
      }
    } catch (_) {}
  }
  return candidates.first;
}

/// The LAN IPv4 address this PC uses to reach [host].
Future<InternetAddress?> localAddressToward(InternetAddress host) async {
  for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in iface.addresses) {
      final x = a.rawAddress, y = host.rawAddress;
      if (x[0] == y[0] && x[1] == y[1] && x[2] == y[2]) return a; // same /24
    }
  }
  return null;
}

/// A CODE27 found on the LAN.
class DiscoveredDevice {
  DiscoveredDevice(this.baseUri, {required this.loggedIn});
  final Uri baseUri;
  final bool loggedIn;
}

/// Looks for a CODE27 on this PC's /24 networks by asking each address for
/// the unauthenticated pairing bootstrap endpoint.
Future<List<DiscoveredDevice>> discoverCode27({int port = 8081, Duration timeout = const Duration(milliseconds: 900)}) async {
  final prefixes = <String>{};
  for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    final name = iface.name.toLowerCase();
    if (name.contains('tailscale') || name.contains('vethernet') || name.contains('wsl')) continue;
    for (final a in iface.addresses) {
      final b = a.rawAddress;
      if (b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168)) {
        prefixes.add('${b[0]}.${b[1]}.${b[2]}');
      }
    }
  }
  final found = <DiscoveredDevice>[];
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    for (final prefix in prefixes) {
      await Future.wait(List.generate(254, (i) async {
        final uri = Uri.parse('http://$prefix.${i + 1}:$port');
        try {
          final req = await client.getUrl(uri.replace(path: '/v1/api/auth/bootstrap'));
          final res = await req.close().timeout(const Duration(seconds: 2));
          final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 2));
          final json = jsonDecode(body);
          final data = json is Map ? (json['data'] ?? json) : null;
          if (data is Map && data.containsKey('device_logged_in')) {
            found.add(DiscoveredDevice(uri, loggedIn: data['device_logged_in'] != false));
          }
        } catch (_) {}
      }));
    }
  } finally {
    client.close(force: true);
  }
  return found;
}
