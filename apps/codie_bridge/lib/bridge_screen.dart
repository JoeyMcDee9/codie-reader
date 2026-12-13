import 'dart:async';

import 'package:codie_bridge_core/codie_bridge_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

class BridgeScreen extends StatefulWidget {
  const BridgeScreen({super.key, required this.service});
  final BridgeService service;

  @override
  State<BridgeScreen> createState() => _BridgeScreenState();
}

class _BridgeScreenState extends State<BridgeScreen> {
  final _log = <ProxyEvent>[];
  late final StreamSubscription<BridgeStatus> _statusSub;
  late final StreamSubscription<ProxyEvent> _logSub;
  bool _showCode = false;

  BridgeService get _svc => widget.service;
  BridgeStatus get _s => _svc.status;

  @override
  void initState() {
    super.initState();
    _statusSub = _svc.changes.listen((_) => setState(() {}));
    _logSub = _svc.log.listen((e) => setState(() {
          _log.insert(0, e);
          if (_log.length > 200) _log.removeLast();
        }));
  }

  @override
  void dispose() {
    _statusSub.cancel();
    _logSub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= 880;
          final status = _statusColumn(context);
          final pairing = _pairingCard(context);
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Row(children: [
                Icon(Icons.router_outlined, size: 32, color: scheme.primary),
                const SizedBox(width: 12),
                Expanded(child: Text('Codie Bridge', style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700))),
                _overallChip(context),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Check again',
                  onPressed: _s.dht == CheckState.working ? null : () => _svc.refresh(forcePublish: true),
                  icon: const Icon(Icons.refresh),
                ),
              ]),
              const SizedBox(height: 4),
              Text(
                'Keep this window open (it can be minimized) so Codie Reader can reach your CODE27 when you are away from home.',
                style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 20),
              if (wide)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(flex: 3, child: status),
                  const SizedBox(width: 20),
                  Expanded(flex: 2, child: pairing),
                ])
              else ...[
                pairing,
                const SizedBox(height: 20),
                status,
              ],
              const SizedBox(height: 20),
              _logCard(context),
            ],
          );
        }),
      ),
    );
  }

  // ---- Overall state --------------------------------------------------

  Widget _overallChip(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, color, icon) = switch (_s) {
      BridgeStatus(device: CheckState.failed) || BridgeStatus(proxy: CheckState.failed) =>
        ('Needs attention', scheme.error, Icons.error_outline),
      BridgeStatus(reachability: Reachability.upnp || Reachability.manualForwarded, dht: CheckState.ok) =>
        ('Ready', Colors.green, Icons.check_circle_outline),
      BridgeStatus(reachability: Reachability.manualForward) => ('Home network only', Colors.orange, Icons.info_outline),
      BridgeStatus(reachability: Reachability.behindCgnat) => ('Home network only', Colors.orange, Icons.info_outline),
      _ => ('Checking…', scheme.onSurfaceVariant, Icons.hourglass_empty),
    };
    return Chip(
      avatar: Icon(icon, color: color, size: 18),
      label: Text(label),
      side: BorderSide(color: color.withValues(alpha: 0.5)),
    );
  }

  // ---- Status checklist -----------------------------------------------

  Widget _statusColumn(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        child: Column(children: [
          _row(
            context,
            state: _s.device,
            title: 'CODE27',
            subtitle: _s.device == CheckState.ok
                ? 'Connected at ${_s.deviceUrl}'
                : _s.deviceError ?? 'Looking for CODE27 on this network…',
            trailing: TextButton(onPressed: _editDevice, child: const Text('Change')),
          ),
          const Divider(height: 1, indent: 56),
          _row(
            context,
            state: _s.proxy,
            title: 'Bridge server',
            subtitle: _s.proxy == CheckState.ok ? 'Listening on port ${_s.port} (encrypted)' : _s.proxyError ?? 'Starting…',
          ),
          const Divider(height: 1, indent: 56),
          _row(
            context,
            state: _s.upnp == CheckState.ok
                ? CheckState.ok
                : _s.upnp == CheckState.failed
                    ? (_s.portForward == CheckState.unknown ? CheckState.working : _s.portForward)
                    : _s.upnp,
            title: 'Router port',
            subtitle: switch ((_s.upnp, _s.portForward)) {
              (CheckState.ok, _) => 'Port ${_s.port} opened automatically on ${_s.routerName ?? 'the router'}',
              (CheckState.failed, CheckState.ok) => 'Port ${_s.port} forwarded manually (confirmed working)',
              (CheckState.failed, CheckState.failed) =>
                "Couldn't confirm a port forward to this PC. If you set one up, check it from your phone "
                    'on mobile data; some routers can\'t be tested from inside. See below.',
              (CheckState.failed, _) => 'UPnP is off; testing for a manual port forward…',
              _ => 'Asking the router to open port ${_s.port}…',
            },
          ),
          const Divider(height: 1, indent: 56),
          _row(
            context,
            state: _s.dht,
            title: 'Address published',
            subtitle: switch (_s.dht) {
              CheckState.ok =>
                'Shared with ${_s.publishedNodes} peers at ${TimeOfDay.fromDateTime(_s.publishedAt!).format(context)}'
                    '${_s.publicIpv4 == null ? '' : ' · internet IP ${_s.publicIpv4}'}'
                    '${_s.ipv6 == null ? '' : ' · IPv6 available'}',
              CheckState.failed => _s.dhtError ?? 'Publishing failed.',
              _ => 'Publishing this PC\'s address (takes about 20 seconds)…',
            },
          ),
        ]),
      ),
      if (_s.reachability == Reachability.manualForward) ...[
        const SizedBox(height: 16),
        _manualForwardCard(context),
      ],
      if (_s.reachability == Reachability.behindCgnat) ...[
        const SizedBox(height: 16),
        _cgnatCard(context),
      ],
    ]);
  }

  Widget _row(BuildContext context, {required CheckState state, required String title, required String subtitle, Widget? trailing}) {
    final scheme = Theme.of(context).colorScheme;
    final leading = switch (state) {
      CheckState.ok => const Icon(Icons.check_circle, color: Colors.green),
      CheckState.failed => Icon(Icons.cancel, color: scheme.error),
      CheckState.working => const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
      CheckState.unknown => Icon(Icons.radio_button_unchecked, color: scheme.outline),
    };
    return ListTile(
      leading: SizedBox(width: 28, child: Center(child: leading)),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: trailing,
    );
  }

  Widget _manualForwardCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final lan = _s.lanIp ?? 'this PC';
    return Card(
      color: Colors.orange.withValues(alpha: 0.10),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            _s.portForward == CheckState.failed ? "Check your router's port forward" : 'Open the port on your router (one time)',
            style: text.titleMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            "Your router didn't let the bridge open a port automatically, so Codie Reader can only reach the bridge "
            'on your home Wi-Fi. To use it from anywhere, do one of these in your router\'s settings page:',
          ),
          const SizedBox(height: 12),
          _step('1', 'Turn on UPnP (often under Firewall, NAT, or Advanced). Then press ↻ above.'),
          _step('2', 'Or add a port forward: external TCP port ${_s.port} → $lan, internal port ${_s.port}.'),
          const SizedBox(height: 8),
          Text(
            'If you forward the port by hand, also reserve $lan for this PC (often called "DHCP reservation" or '
            '"static lease") so the forward keeps working after a restart.',
            style: text.bodySmall,
          ),
          if (_s.ipv6 != null) ...[
            const SizedBox(height: 8),
            Text(
              'This PC also has an IPv6 address, which the phone tries first. Whether it works depends on your '
              "router's IPv6 firewall; Codie Reader's connection test will tell you.",
              style: text.bodySmall,
            ),
          ],
        ]),
      ),
    );
  }

  Widget _cgnatCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      color: Colors.orange.withValues(alpha: 0.10),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text("Your internet connection doesn't allow incoming connections", style: text.titleMedium),
          const SizedBox(height: 8),
          Text(
            'Your router\'s internet address (${_s.routerWanIp}) is not the address the internet sees '
            '(${_s.publicIpv4 ?? 'unknown'}). This happens with carrier-grade NAT, or when there are two routers. '
            'Port forwarding on this router alone can\'t fix it.',
          ),
          const SizedBox(height: 8),
          Text(
            _s.ipv6 != null
                ? 'IPv6 may still work, since it has no NAT. Otherwise ask your internet provider for a public IPv4 '
                    'address, or forward the port on both routers.'
                : 'Ask your internet provider for a public IPv4 address, or forward the port on both routers.',
            style: text.bodySmall,
          ),
        ]),
      ),
    );
  }

  Widget _step(String n, String body) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(radius: 11, child: Text(n, style: const TextStyle(fontSize: 12))),
          const SizedBox(width: 10),
          Expanded(child: Text(body)),
        ]),
      );

  // ---- Pairing ----------------------------------------------------------

  Widget _pairingCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final code = _svc.setupCode().encode();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Connect Codie Reader', style: text.titleMedium),
          const SizedBox(height: 6),
          Text(
            'In Codie Reader, open Settings → CODE27 connection → Home bridge, tap "Scan setup code" and point the camera at this code.',
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          Center(
            child: _showCode
                ? Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                    child: QrImageView(data: code, size: 240, backgroundColor: Colors.white),
                  )
                : SizedBox(
                    height: 264,
                    child: Center(
                      child: FilledButton.tonalIcon(
                        onPressed: () => setState(() => _showCode = true),
                        icon: const Icon(Icons.qr_code_2),
                        label: const Text('Show setup code'),
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 12),
          Text(
            'Anyone with this code can use your CODE27 through this bridge, so only show it to your own phone.',
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Row(children: [
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Setup code copied')));
              },
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy as text'),
            ),
            const Spacer(),
            if (_showCode)
              TextButton(onPressed: () => setState(() => _showCode = false), child: const Text('Hide')),
          ]),
        ]),
      ),
    );
  }

  // ---- Log ----------------------------------------------------------------

  Widget _logCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: ExpansionTile(
        shape: const Border(),
        title: Text('Activity', style: text.titleSmall),
        subtitle: Text(
          _svc.status.proxy == CheckState.ok ? '${_log.length} events' : 'Bridge not running',
          style: text.bodySmall,
        ),
        children: [
          SizedBox(
            height: 220,
            child: _log.isEmpty
                ? Center(child: Text('Nothing yet', style: text.bodySmall))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    itemCount: _log.length,
                    itemBuilder: (context, i) {
                      final e = _log[i];
                      final t = TimeOfDay.fromDateTime(e.time).format(context);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          '$t  ${e.message}',
                          style: text.bodySmall?.copyWith(
                            fontFamily: 'Consolas',
                            color: e.isError ? scheme.error : null,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  // ---- Device address dialog ---------------------------------------------

  Future<void> _editDevice() async {
    final controller = TextEditingController(text: _s.deviceUrl ?? 'http://');
    var searching = false;
    var found = <DiscoveredDevice>[];
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('CODE27 address'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: controller,
                decoration: const InputDecoration(labelText: 'Address', hintText: 'http://192.168.1.50:8081'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: searching
                    ? null
                    : () async {
                        setLocal(() => searching = true);
                        final f = await _svc.findDevices();
                        setLocal(() {
                          searching = false;
                          found = f;
                        });
                      },
                icon: searching
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.search),
                label: Text(searching ? 'Searching…' : 'Search this network'),
              ),
              for (final d in found)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.smart_toy_outlined),
                  title: Text(d.baseUri.toString()),
                  subtitle: Text(d.loggedIn ? 'CODE27' : 'CODE27 (not logged in)'),
                  onTap: () => controller.text = d.baseUri.toString(),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (result == null || result.isEmpty) return;
    var url = result;
    if (!url.startsWith(RegExp(r'https?://'))) url = 'http://$url';
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    await _svc.setDeviceUrl(url);
  }
}
