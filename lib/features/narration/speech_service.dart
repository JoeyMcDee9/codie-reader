import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../core/config/app_settings.dart';

/// Speaks text with the phone's text-to-speech. The app is used away from
/// CODE27, so speech never goes to the device. [speak] completes when
/// playback finishes.
class SpeechService {
  SpeechService(this._settings);

  final AppSettings _settings;
  final _tts = FlutterTts();
  bool _ready = false;

  Future<void> _init() async {
    if (_ready) return;
    await _tts.awaitSpeakCompletion(true);
    await _tts.setSpeechRate(_settings.speechRate);
    _ready = true;
  }

  Future<void> speak(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    await _init();
    await _tts.speak(trimmed);
  }

  Future<void> stop() => _tts.stop();
}

final speechServiceProvider = Provider<SpeechService>((ref) {
  final service = SpeechService(ref.watch(settingsProvider));
  ref.onDispose(service.stop);
  return service;
});
