import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:codie_bridge_core/codie_bridge_core.dart' show BridgeSetupCode, EndpointSource;

import '../../core/config/app_settings.dart';
import '../../core/network/base_url.dart';
import '../../integrations/codie/code27/code27_bridge_link.dart';
import '../../integrations/codie/code27/code27_client.dart';
import '../../integrations/codie/code27/code27_codie_api.dart';
import '../../integrations/codie/code27/code27_credentials.dart';
import '../../integrations/codie/code27/code27_pairing.dart';
import '../../integrations/codie/codie_api.dart';
import 'bridge_scan_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final _url = TextEditingController(text: ref.read(settingsProvider).baseUrl);
  bool _busy = false;
  String? _status;
  bool? _statusOk;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  AppSettings get _s => ref.read(settingsProvider);
  Future<void> _save(AppSettings next) => ref.read(settingsProvider.notifier).update(next);

  Future<String?> _saveUrl() async {
    final url = normalizeBaseUrl(_url.text);
    if (url.isEmpty) {
      _setStatus(false, 'Enter the CODE27 address first.');
      return null;
    }
    _url.text = url;
    await _save(_s.copyWith(baseUrl: url));
    return url;
  }

  void _setStatus(bool ok, String? msg) => setState(() {
        _statusOk = ok;
        _status = msg;
      });

  bool get _bridgeMode => _s.connectionMode == ConnectionMode.bridge;

  /// A client for the current mode, or null (with a status message) if the
  /// mode isn't set up yet.
  Future<Code27Client?> _client({Code27Credentials? credentials}) async {
    if (_bridgeMode) {
      final link = ref.read(bridgeLinkProvider);
      if (link == null) {
        _setStatus(false, 'Add your bridge first: scan the setup code shown in Codie Bridge on your PC.');
        return null;
      }
      link.onLog = (line) {
        if (mounted) setState(() => _status = line);
      };
      return Code27Client(bridge: link, credentials: credentials);
    }
    final url = await _saveUrl();
    if (url == null) return null;
    return Code27Client(baseUrl: url, credentials: credentials);
  }

  Future<void> _pair() async {
    final client = await _client();
    if (client == null) return;
    setState(() {
      _busy = true;
      _statusOk = null;
    });
    final pairing = Code27Pairing(client);
    try {
      final challenge = await pairing.request();
      if (!mounted) return;
      final code = await _askForCode(challenge);
      if (code == null) {
        await pairing.cancel(challenge);
        _setStatus(false, 'Pairing cancelled.');
        return;
      }
      final creds = await pairing.confirm(challenge, code);
      await ref.read(code27CredentialsProvider.notifier).set(creds);
      await _save(_s.copyWith(useMock: false));
      _setStatus(
        creds.isPermanent,
        creds.isPermanent
            ? 'Paired with ${creds.displayName}. The pairing is permanent.'
            : 'Paired with ${creds.displayName}, but CODE27 only allowed a temporary pairing '
                '(${creds.authScope}): it lasts 12 hours or until CODE27 restarts.',
      );
      await _test();
    } on CodieApiException catch (e) {
      _setStatus(false, e.message);
    } finally {
      pairing.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askForCode(PairingChallenge challenge) {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Enter pairing code'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('CODE27 is now showing a six-digit code. Enter it here.'),
          if (challenge.expiresAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Expires at ${TimeOfDay.fromDateTime(challenge.expiresAt!).format(ctx)}',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(fontSize: 24, letterSpacing: 8),
            textAlign: TextAlign.center,
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => ctrl.text.length == 6 ? Navigator.pop(ctx, ctrl.text) : null,
            child: const Text('Pair'),
          ),
        ],
      ),
    );
  }

  Future<void> _test() async {
    final creds = ref.read(code27CredentialsProvider);
    if (creds == null) {
      _setStatus(false, 'Not paired yet. Tap "Pair with CODE27".');
      return;
    }
    final client = await _client(credentials: creds);
    if (client == null) return;
    setState(() {
      _busy = true;
      _statusOk = null;
    });
    // Find the bridge from scratch so the test reflects the current network.
    client.bridge?.invalidate();
    final api = Code27CodieApi(client);
    final result = await api.health();
    api.dispose();
    if (!mounted) return;
    setState(() => _busy = false);
    final via = switch (client.bridge?.current?.source) {
      EndpointSource.lan => ' · through the bridge on home Wi-Fi',
      EndpointSource.cached || EndpointSource.dht => ' · through the bridge over the internet',
      null => '',
    };
    _setStatus(
      result.ok,
      result.ok ? '${result.message} (${result.latency?.inMilliseconds ?? '?'} ms)$via' : result.message,
    );
  }

  Future<void> _addBridge({bool paste = false}) async {
    final String? raw;
    if (paste) {
      final ctrl = TextEditingController();
      raw = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Paste setup code'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            minLines: 3,
            maxLines: 5,
            decoration: const InputDecoration(hintText: 'codiebridge:1?k=…'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Add')),
          ],
        ),
      );
    } else {
      raw = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const BridgeScanScreen()));
    }
    if (raw == null || raw.trim().isEmpty) return;
    final BridgeSetupCode code;
    try {
      code = BridgeSetupCode.parse(raw);
    } on FormatException catch (e) {
      _setStatus(false, "That isn't a Codie Bridge setup code (${e.message}).");
      return;
    }
    await ref.read(bridgeCodeProvider.notifier).set(code);
    await _save(_s.copyWith(connectionMode: ConnectionMode.bridge));
    _setStatus(true, 'Bridge added.');
    if (ref.read(code27CredentialsProvider) == null) {
      _setStatus(true, 'Bridge added. Now pair with CODE27 (you need to see its screen for the code).');
    } else {
      await _test();
    }
  }

  Future<void> _removeBridge() async {
    await ref.read(bridgeCodeProvider.notifier).clear();
    _setStatus(false, 'Bridge removed.');
  }

  Future<void> _unpair() async {
    await ref.read(code27CredentialsProvider.notifier).clear();
    _setStatus(false, 'Unpaired. The app now uses the offline mock companion.');
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final creds = ref.watch(code27CredentialsProvider);
    final bridge = ref.watch(bridgeCodeProvider);
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: CustomScrollView(slivers: [
        const SliverAppBar.large(title: Text('Settings')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          sliver: SliverList.list(children: [
            // ------------------------------------------------ Appearance
            const _SectionLabel('Appearance'),
            _Group(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text('Theme', style: t.titleSmall),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ThemeMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_outlined), label: Text('System')),
                      ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), label: Text('Light')),
                      ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), label: Text('Dark')),
                    ],
                    selected: {s.themeMode},
                    onSelectionChanged: (v) => _save(s.copyWith(themeMode: v.first)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(children: [
                  Text('Accent colour', style: t.titleSmall),
                  const Spacer(),
                  Text(s.accent.label, style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Wrap(spacing: 4, runSpacing: 8, children: [
                  for (final a in AppAccent.values)
                    _AccentSwatch(
                      accent: a,
                      selected: s.accent == a,
                      onTap: () => _save(s.copyWith(accent: a)),
                    ),
                ]),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.contrast_rounded),
                title: const Text('Black background'),
                subtitle: const Text('Pure black in dark mode. Easier on OLED screens at night.'),
                value: s.pureBlack,
                onChanged: (v) => _save(s.copyWith(pureBlack: v)),
              ),
            ]),

            // ------------------------------------------------ CODE27
            const _SectionLabel('CODE27 connection'),
            _Group(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ConnectionMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                          value: ConnectionMode.bridge, icon: Icon(Icons.router_outlined), label: Text('Home bridge')),
                      ButtonSegment(
                          value: ConnectionMode.direct, icon: Icon(Icons.dns_outlined), label: Text('Direct address')),
                    ],
                    selected: {s.connectionMode},
                    onSelectionChanged: (v) {
                      _status = null;
                      _save(s.copyWith(connectionMode: v.first));
                    },
                  ),
                ),
              ),
              if (s.connectionMode == ConnectionMode.bridge) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'Run Codie Bridge on a PC at home, on the same network as CODE27. Then scan the setup code it '
                    'shows. Works on home Wi-Fi and from anywhere else, with no VPN.',
                    style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                ListTile(
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: bridge == null ? scheme.surfaceContainerHighest : scheme.primaryContainer,
                    child: Icon(Icons.router_outlined,
                        size: 20, color: bridge == null ? scheme.onSurfaceVariant : scheme.onPrimaryContainer),
                  ),
                  title: Text(bridge == null ? 'No bridge added' : 'Bridge added'),
                  subtitle: bridge == null
                      ? null
                      : Text(bridge.lanHost == null ? 'Found over the internet' : 'Home address ${bridge.lanHost}'),
                  trailing: bridge == null
                      ? null
                      : TextButton(onPressed: _busy ? null : _removeBridge, child: const Text('Remove')),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _addBridge(),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: Text(bridge == null ? 'Scan setup code' : 'Scan again'),
                    ),
                    TextButton.icon(
                      onPressed: _busy ? null : () => _addBridge(paste: true),
                      icon: const Icon(Icons.content_paste_rounded),
                      label: const Text('Paste code'),
                    ),
                  ]),
                ),
              ] else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    "Enter CODE27's address: its home network IP (only works on home Wi-Fi), or its Tailscale / VPN "
                    'IP. Port 8081.',
                    style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: TextField(
                    controller: _url,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'CODE27 address',
                      hintText: 'http://192.168.1.50:8081',
                      prefixIcon: Icon(Icons.dns_outlined),
                    ),
                    onSubmitted: (_) => _saveUrl(),
                  ),
                ),
              ],
              ListTile(
                leading: CircleAvatar(
                  radius: 18,
                  backgroundColor: creds == null ? scheme.surfaceContainerHighest : scheme.primaryContainer,
                  child: Icon(creds == null ? Icons.link_off_rounded : Icons.link_rounded,
                      size: 20, color: creds == null ? scheme.onSurfaceVariant : scheme.onPrimaryContainer),
                ),
                title: Text(creds == null ? 'Not paired' : 'Paired with ${creds.displayName}'),
                subtitle: creds == null
                    ? null
                    : Text(
                        creds.isPermanent
                            ? 'Permanent pairing'
                            : 'Temporary pairing: CODE27 only allowed 12 hours, and it ends if CODE27 restarts. '
                                'Tap "Pair again" for a permanent one.',
                        style: creds.isPermanent ? null : TextStyle(color: scheme.error),
                      ),
                trailing:
                    creds == null ? null : TextButton(onPressed: _busy ? null : _unpair, child: const Text('Unpair')),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _pair,
                    icon: const Icon(Icons.phonelink_lock),
                    label: Text(creds == null ? 'Pair with CODE27' : 'Pair again'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _busy || creds == null ? null : _test,
                    icon: const Icon(Icons.wifi_tethering),
                    label: const Text('Test connection'),
                  ),
                ]),
              ),
              if (_busy)
                const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 8), child: LinearProgressIndicator()),
              if (_status != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(children: [
                    Icon(
                        _statusOk == true
                            ? Icons.check_circle_rounded
                            : _statusOk == null
                                ? Icons.hourglass_top_rounded
                                : Icons.info_outline_rounded,
                        size: 20,
                        color: _statusOk == true
                            ? Colors.green
                            : _statusOk == null
                                ? scheme.onSurfaceVariant
                                : scheme.error),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_status!, style: t.bodySmall)),
                  ]),
                ),
              SwitchListTile(
                secondary: const Icon(Icons.science_outlined),
                title: const Text('Use offline mock companion'),
                subtitle: const Text('Try the app without CODE27.'),
                value: s.useMock || creds == null,
                onChanged: creds == null ? null : (v) => _save(_s.copyWith(useMock: v)),
              ),
            ]),

            // ------------------------------------------------ Companion
            const _SectionLabel('Companion'),
            _Group(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Text('How often Codie chimes in while you read', style: t.titleSmall),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<InterjectionFrequency>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: InterjectionFrequency.off, label: Text('Off')),
                      ButtonSegment(value: InterjectionFrequency.rare, label: Text('Rare')),
                      ButtonSegment(value: InterjectionFrequency.normal, label: Text('Normal')),
                      ButtonSegment(value: InterjectionFrequency.chatty, label: Text('Chatty')),
                    ],
                    selected: {s.interjectionFrequency},
                    onSelectionChanged: (v) => _save(s.copyWith(interjectionFrequency: v.first)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text(
                  s.interjectionFrequency == InterjectionFrequency.off
                      ? 'Codie only talks when you start the conversation.'
                      : 'About every ${s.interjectionFrequency.pages} new pages, '
                          'at most once every ${s.interjectionFrequency.minGap.inMinutes} minutes.',
                  style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.graphic_eq_rounded),
                title: const Text("Hear Codie's voice"),
                subtitle: const Text("Replies are spoken in Codie's real voice, streamed from CODE27 to this phone. "
                    "Nothing plays on the device."),
                value: s.speakReplies,
                onChanged: (v) => _save(s.copyWith(speakReplies: v)),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.campaign_outlined),
                title: const Text('Speak interjections aloud'),
                value: s.speakInterjections,
                onChanged: (v) => _save(s.copyWith(speakInterjections: v)),
              ),
            ]),

            // ------------------------------------------------ Voice
            const _SectionLabel('Read-aloud'),
            _Group(children: [
              ListTile(
                leading: const Icon(Icons.speed_rounded),
                title: const Text('Voice speed'),
                subtitle: const Text("Book read-aloud uses this phone's text-to-speech."),
                trailing: Text('${s.speechRate.toStringAsFixed(1)}×'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Slider(
                  value: s.speechRate,
                  min: 0.2,
                  max: 1.0,
                  divisions: 8,
                  label: s.speechRate.toStringAsFixed(1),
                  onChanged: (v) => _save(s.copyWith(speechRate: v)),
                ),
              ),
            ]),

            // ------------------------------------------------ Developer
            const _SectionLabel('Developer'),
            _Group(children: [
              SwitchListTile(
                secondary: Icon(Icons.developer_mode_rounded, color: s.devMode ? scheme.tertiary : null),
                title: const Text('Developer mode'),
                subtitle: const Text('Adds developer tools to the reader: interject now, save memories now, '
                    'and the counters behind interjections.'),
                value: s.devMode,
                onChanged: (v) => _save(s.copyWith(devMode: v)),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
        child: Text(text,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );
}

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children));
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({required this.accent, required this.selected, required this.onTap});
  final AppAccent accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final scheme = ColorScheme.fromSeed(seedColor: accent.seed, brightness: brightness);
    return Tooltip(
      message: accent.label,
      child: InkResponse(
        onTap: onTap,
        radius: 28,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 46,
          height: 46,
          margin: const EdgeInsets.all(2),
          padding: EdgeInsets.all(selected ? 4 : 0),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: selected ? scheme.primary : Colors.transparent, width: 2.5),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: SweepGradient(colors: [
                scheme.primary,
                scheme.primary,
                scheme.tertiary,
                scheme.tertiary,
                scheme.secondaryContainer,
                scheme.secondaryContainer,
                scheme.primary,
              ], stops: const [0, 0.33, 0.33, 0.66, 0.66, 0.999, 1]),
            ),
            child: selected
                ? Icon(Icons.check_rounded, size: 20, color: scheme.onPrimary)
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}
