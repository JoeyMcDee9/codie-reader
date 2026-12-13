// StreamAudioSource is marked experimental in just_audio, but it is the
// supported way to play in-memory audio.
// ignore_for_file: experimental_member_use
import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../integrations/codie/codie_api.dart';

/// Plays Codie's real voice on the phone: segments streamed from CODE27 are
/// queued and played back-to-back as they arrive, so speech starts after the
/// first sentence rather than after the whole reply.
class VoicePlayer {
  final _player = AudioPlayer();
  final _queue = Queue<VoiceSegment>();
  bool _running = false;
  int _generation = 0;
  final _speaking = StreamController<bool>.broadcast();

  Stream<bool> get speakingStream => _speaking.stream;
  bool get isSpeaking => _running;

  /// Adds a segment to the end of the current utterance.
  void enqueue(VoiceSegment segment) {
    _queue.add(segment);
    if (!_running) unawaited(_drain(_generation));
  }

  /// Replays a whole cached reply from the start, replacing anything playing.
  Future<void> playAll(List<VoiceSegment> segments) async {
    await stop();
    segments.forEach(enqueue);
    await waitUntilIdle();
  }

  Future<void> waitUntilIdle() async {
    while (_running) {
      await speakingStream.firstWhere((s) => !s);
    }
  }

  Future<void> _drain(int generation) async {
    _running = true;
    _speaking.add(true);
    try {
      while (_queue.isNotEmpty && generation == _generation) {
        final seg = _queue.removeFirst();
        try {
          await _player.setAudioSource(_BytesSource(seg.bytes, seg.mimeType));
          await _player.play();
          // Some platforms return from play() early; also wait for the end.
          if (_player.processingState != ProcessingState.completed) {
            await _player.processingStateStream.firstWhere(
              (s) => s == ProcessingState.completed || s == ProcessingState.idle,
            );
          }
        } catch (_) {
          // Skip an undecodable segment rather than stalling the reply.
        }
      }
    } finally {
      if (generation == _generation) {
        _running = false;
        _speaking.add(false);
      }
    }
  }

  Future<void> stop() async {
    _generation++;
    _queue.clear();
    await _player.stop();
    if (_running) {
      _running = false;
      _speaking.add(false);
    }
  }

  Future<void> dispose() async {
    await stop();
    await _player.dispose();
    await _speaking.close();
  }
}

class _BytesSource extends StreamAudioSource {
  _BytesSource(this._bytes, this._mime);
  final Uint8List _bytes;
  final String _mime;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    start ??= 0;
    end ??= _bytes.length;
    return StreamAudioResponse(
      sourceLength: _bytes.length,
      contentLength: end - start,
      offset: start,
      stream: Stream.value(Uint8List.sublistView(_bytes, start, end)),
      contentType: _mime,
    );
  }
}

final voicePlayerProvider = Provider<VoicePlayer>((ref) {
  final player = VoicePlayer();
  ref.onDispose(player.dispose);
  return player;
});
