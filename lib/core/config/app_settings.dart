import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show Color, ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

/// Accent colours the whole UI is generated from (Material 3 seed colours).
enum AppAccent {
  sakura('Sakura', Color(0xFFE91E63)),
  lavender('Lavender', Color(0xFF7E57C2)),
  ocean('Ocean', Color(0xFF1E88E5)),
  mint('Mint', Color(0xFF26A69A)),
  sunset('Sunset', Color(0xFFFF7043)),
  honey('Honey', Color(0xFFF9A825)),
  slate('Slate', Color(0xFF607D8B));

  const AppAccent(this.label, this.seed);
  final String label;
  final Color seed;
}

/// How chatty the companion is while you read.
enum InterjectionFrequency {
  off(pages: 0, minGap: Duration.zero),
  rare(pages: 12, minGap: Duration(minutes: 10)),
  normal(pages: 6, minGap: Duration(minutes: 4)),
  chatty(pages: 3, minGap: Duration(minutes: 2));

  const InterjectionFrequency({required this.pages, required this.minGap});

  /// Pages turned between interjections.
  final int pages;

  /// Minimum wall-clock gap between interjections.
  final Duration minGap;
}

/// How the app reaches CODE27.
enum ConnectionMode {
  /// Through a Codie Bridge PC at home (works from anywhere, no VPN).
  bridge,

  /// Straight to the device's address (home Wi-Fi, Tailscale or other VPN).
  direct,
}

class AppSettings {
  const AppSettings({
    this.baseUrl = '',
    this.connectionMode = ConnectionMode.bridge,
    this.useMock = true,
    this.interjectionFrequency = InterjectionFrequency.normal,
    this.speakReplies = false,
    this.speakInterjections = false,
    this.speechRate = 0.5,
    this.themeMode = ThemeMode.system,
    this.accent = AppAccent.sakura,
    this.pureBlack = false,
    this.devMode = false,
  });

  /// CODE27 address for [ConnectionMode.direct], e.g. http://192.168.1.50:8081
  /// or a Tailscale IP.
  final String baseUrl;
  final ConnectionMode connectionMode;
  final bool useMock;
  final InterjectionFrequency interjectionFrequency;
  /// Speak chat/selection replies in Codie's real voice, streamed to the phone.
  final bool speakReplies;
  final bool speakInterjections;
  final double speechRate;

  /// Light, dark or follow the system.
  final ThemeMode themeMode;
  final AppAccent accent;

  /// True-black backgrounds in dark mode (OLED-friendly for night reading).
  final bool pureBlack;

  /// Developer mode: shows the developer tools (e.g. "interject now") in the reader.
  final bool devMode;

  bool get hasServer => baseUrl.trim().isNotEmpty;

  AppSettings copyWith({
    String? baseUrl,
    ConnectionMode? connectionMode,
    bool? useMock,
    InterjectionFrequency? interjectionFrequency,
    bool? speakReplies,
    bool? speakInterjections,
    double? speechRate,
    ThemeMode? themeMode,
    AppAccent? accent,
    bool? pureBlack,
    bool? devMode,
  }) =>
      AppSettings(
        baseUrl: baseUrl ?? this.baseUrl,
        connectionMode: connectionMode ?? this.connectionMode,
        useMock: useMock ?? this.useMock,
        interjectionFrequency: interjectionFrequency ?? this.interjectionFrequency,
        speakReplies: speakReplies ?? this.speakReplies,
        speakInterjections: speakInterjections ?? this.speakInterjections,
        speechRate: speechRate ?? this.speechRate,
        themeMode: themeMode ?? this.themeMode,
        accent: accent ?? this.accent,
        pureBlack: pureBlack ?? this.pureBlack,
        devMode: devMode ?? this.devMode,
      );
}

/// Persists settings in SharedPreferences. Pairing secrets are stored
/// separately in secure storage (see Code27CredentialStore).
class SettingsRepository {
  SettingsRepository(this._prefs);

  final SharedPreferences _prefs;

  static const _kBaseUrl = 'baseUrl';
  static const _kUseMock = 'useMock';
  static const _kConnectionMode = 'connectionMode';
  static const _kFreq = 'interjectionFrequency';
  static const _kSpeakInterjections = 'speakInterjections';
  static const _kSpeechRate = 'speechRate';
  static const _kSpeakReplies = 'speakReplies';
  static const _kThemeMode = 'themeMode';
  static const _kAccent = 'accent';
  static const _kPureBlack = 'pureBlack';
  static const _kDevMode = 'devMode';

  static T _byName<T extends Enum>(List<T> values, String? name, T fallback) =>
      values.firstWhere((v) => v.name == name, orElse: () => fallback);

  AppSettings load() {
    final freqName = _prefs.getString(_kFreq);
    final baseUrl = _prefs.getString(_kBaseUrl) ?? '';
    return AppSettings(
      baseUrl: baseUrl,
      // Installs from before the bridge existed keep their direct address.
      connectionMode: _byName(ConnectionMode.values, _prefs.getString(_kConnectionMode),
          baseUrl.isNotEmpty ? ConnectionMode.direct : ConnectionMode.bridge),
      useMock: _prefs.getBool(_kUseMock) ?? true,
      interjectionFrequency: InterjectionFrequency.values.firstWhere(
        (f) => f.name == freqName,
        orElse: () => InterjectionFrequency.normal,
      ),
      speakReplies: _prefs.getBool(_kSpeakReplies) ?? false,
      speakInterjections: _prefs.getBool(_kSpeakInterjections) ?? false,
      speechRate: _prefs.getDouble(_kSpeechRate) ?? 0.5,
      themeMode: _byName(ThemeMode.values, _prefs.getString(_kThemeMode), ThemeMode.system),
      accent: _byName(AppAccent.values, _prefs.getString(_kAccent), AppAccent.sakura),
      pureBlack: _prefs.getBool(_kPureBlack) ?? false,
      devMode: _prefs.getBool(_kDevMode) ?? false,
    );
  }

  Future<void> save(AppSettings s) async {
    await _prefs.setString(_kBaseUrl, s.baseUrl.trim());
    await _prefs.setBool(_kUseMock, s.useMock);
    await _prefs.setString(_kConnectionMode, s.connectionMode.name);
    await _prefs.setString(_kFreq, s.interjectionFrequency.name);
    await _prefs.setBool(_kSpeakInterjections, s.speakInterjections);
    await _prefs.setDouble(_kSpeechRate, s.speechRate);
    await _prefs.setBool(_kSpeakReplies, s.speakReplies);
    await _prefs.setString(_kThemeMode, s.themeMode.name);
    await _prefs.setString(_kAccent, s.accent.name);
    await _prefs.setBool(_kPureBlack, s.pureBlack);
    await _prefs.setBool(_kDevMode, s.devMode);
  }
}

/// Overridden in main() once SharedPreferences is loaded.
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => throw UnimplementedError('settingsRepositoryProvider not overridden'),
);

/// Initial settings loaded before runApp; overridden in main().
final initialSettingsProvider = Provider<AppSettings>((ref) => const AppSettings());

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.watch(initialSettingsProvider);

  Future<void> update(AppSettings next) async {
    state = next;
    await ref.read(settingsRepositoryProvider).save(next);
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
