import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_settings.dart';
import 'code27/code27_bridge_link.dart';
import 'code27/code27_client.dart';
import 'code27/code27_codie_api.dart';
import 'code27/code27_credentials.dart';
import 'codie_api.dart';
import 'mock_codie_api.dart';
import 'prompt_builder.dart';

/// True when the app should talk to a real, paired CODE27.
final usingRealCompanionProvider = Provider<bool>((ref) {
  final s = ref.watch(settingsProvider);
  final creds = ref.watch(code27CredentialsProvider);
  final reachable = switch (s.connectionMode) {
    ConnectionMode.direct => s.hasServer,
    ConnectionMode.bridge => ref.watch(bridgeLinkProvider) != null,
  };
  return !s.useMock && reachable && creds != null;
});

/// A CODE27 client for the current connection mode. Without [credentials]
/// it is unsigned (for pairing).
Code27Client code27ClientFor(Ref ref, {Code27Credentials? credentials}) {
  final s = ref.read(settingsProvider);
  return s.connectionMode == ConnectionMode.bridge
      ? Code27Client(bridge: ref.read(bridgeLinkProvider), credentials: credentials)
      : Code27Client(baseUrl: s.baseUrl, credentials: credentials);
}

/// The active companion backend. Rebuilt automatically when the address,
/// pairing credentials or mock toggle change.
final codieApiProvider = Provider<CodieApi>((ref) {
  ref.watch(settingsProvider.select((s) => (s.baseUrl, s.connectionMode)));
  ref.watch(bridgeLinkProvider);
  final creds = ref.watch(code27CredentialsProvider);
  final CodieApi api = ref.watch(usingRealCompanionProvider)
      ? Code27CodieApi(code27ClientFor(ref, credentials: creds))
      : MockCodieApi();
  ref.onDispose(api.dispose);
  return api;
});

final promptBuilderProvider = Provider<PromptBuilder>((ref) => const PromptBuilder());

/// Character portrait for the in-app avatar card.
final avatarImageProvider = FutureProvider<Uint8List?>((ref) {
  return ref.watch(codieApiProvider).avatarImage();
});

/// Live companion state (idle / thinking / talking …), polled while watched.
final companionPresenceProvider = StreamProvider.autoDispose<CompanionPresence>((ref) async* {
  final api = ref.watch(codieApiProvider);
  while (true) {
    yield await api.presence();
    await Future<void>.delayed(const Duration(seconds: 2));
  }
});
