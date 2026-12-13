import 'dart:io';

import 'package:codie_bridge_core/codie_bridge_core.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge_screen.dart';

/// Where the bridge keeps its identity and settings:
/// %APPDATA%\CodieBridge\bridge.json on Windows.
File configFile() {
  final base = Platform.environment['APPDATA'] ??
      Platform.environment['XDG_CONFIG_HOME'] ??
      '${Platform.environment['HOME'] ?? '.'}/.config';
  return File('$base${Platform.pathSeparator}CodieBridge${Platform.pathSeparator}bridge.json');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final file = configFile();
  final config = await BridgeConfig.loadOrCreate(file);
  final service = BridgeService(config, file);
  _logToFile(service, File('${file.parent.path}${Platform.pathSeparator}bridge.log'));
  runApp(BridgeApp(service: service));
  await service.start();
}

class BridgeApp extends StatelessWidget {
  const BridgeApp({super.key, required this.service});
  final BridgeService service;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) {
      final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF7C5CFF), brightness: b);
      return ThemeData(
        colorScheme: scheme,
        brightness: b,
        cardTheme: CardThemeData(
          elevation: 0,
          margin: EdgeInsets.zero,
          color: scheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        ),
      );
    }

    return MaterialApp(
      title: 'Codie Bridge',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: BridgeScreen(service: service),
    );
  }
}

/// Appends activity to bridge.log next to the settings, so problems that
/// happened while you were away can be looked at later. Starts over once the
/// file passes 1 MB.
void _logToFile(BridgeService service, File log) {
  try {
    if (log.existsSync() && log.lengthSync() > 1024 * 1024) log.deleteSync();
  } catch (_) {}
  final sink = log.openWrite(mode: FileMode.append);
  sink.writeln('--- Codie Bridge started ${DateTime.now().toIso8601String()}');
  service.log.listen((e) => sink.writeln('${e.time.toIso8601String()} ${e.isError ? 'ERROR ' : ''}${e.message}'));
}
