import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/config/app_settings.dart';
import 'router.dart';
import 'theme.dart';

class CodieReaderApp extends ConsumerWidget {
  const CodieReaderApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (accent, mode, pureBlack) =
        ref.watch(settingsProvider.select((s) => (s.accent, s.themeMode, s.pureBlack)));
    return MaterialApp.router(
      title: 'Codie Reader',
      debugShowCheckedModeBanner: false,
      themeMode: mode,
      theme: AppTheme.build(accent, Brightness.light),
      darkTheme: AppTheme.build(accent, Brightness.dark, pureBlack: pureBlack),
      themeAnimationDuration: const Duration(milliseconds: 350),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
