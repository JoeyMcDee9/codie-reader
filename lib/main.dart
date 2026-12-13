import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'core/config/app_settings.dart';
import 'package:flutter/foundation.dart';

import 'integrations/codie/code27/code27_bridge_link.dart';
import 'integrations/codie/code27/code27_credentials.dart';
import 'integrations/codie/code27/code27_turn_audio.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Debug builds trace the voice stream protocol to logcat.
  if (kDebugMode) Code27TurnAudio.debugLog = (line) => debugPrint('[voice] $line');

  final prefs = await SharedPreferences.getInstance();
  final repo = SettingsRepository(prefs);
  final credentials = await Code27CredentialStore(const FlutterSecureStorage()).load();
  final bridgeCode = await BridgeCodeStore(const FlutterSecureStorage()).load();

  runApp(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(repo),
        initialSettingsProvider.overrideWithValue(repo.load()),
        initialCredentialsProvider.overrideWithValue(credentials),
        initialBridgeCodeProvider.overrideWithValue(bridgeCode),
        sharedPrefsProvider.overrideWithValue(prefs),
      ],
      child: const CodieReaderApp(),
    ),
  );
}
