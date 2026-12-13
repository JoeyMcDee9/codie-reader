import 'dart:convert';
import 'dart:io';
import 'package:codie_bridge_core/codie_bridge_core.dart';

/// Prints the setup code of the bridge whose config is at args[0].
Future<void> main(List<String> args) async {
  final c = BridgeConfig.fromJson(jsonDecode(await File(args[0]).readAsString()) as Map<String, dynamic>);
  final id = c.identity;
  stdout.write(BridgeSetupCode(
    publicKey: id.publicKey, token: id.token, certFingerprint: id.certFingerprint,
    lanHost: args.length > 1 ? args[1] : null, lanPort: c.port,
  ).encode());
}
