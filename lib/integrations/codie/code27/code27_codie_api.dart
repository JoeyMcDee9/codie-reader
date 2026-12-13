import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:uuid/uuid.dart';

import '../codie_api.dart';
import 'code27_client.dart';
import 'code27_turn_audio.dart';

/// [CodieApi] backed by the CODE27 Local Network API (spec v1).
///
/// The app is meant for talking to Codie while away from the device, so
/// nothing is played on CODE27: turns use `output.speech = none` (text only)
/// or `client` (Codie's real voice streamed to the phone over the turn audio
/// WebSocket). /tts/utterances is not used because it plays on the device.
///
/// - Chat: POST /data/user/chat/turns with text input, then poll
///   GET /data/user/chat/turns/{id} and emit the growing `assistant_text`.
/// - Avatar: current slot/outfit portrait plus conversation state.
class Code27CodieApi implements CodieApi {
  Code27CodieApi(this._client, {this.pollInterval = const Duration(milliseconds: 400)});

  final Code27Client _client;
  final Duration pollInterval;
  static const _uuid = Uuid();

  int? _slot;
  DateTime _slotFetchedAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const _terminalTurn = {'completed', 'failed', 'cancelled'};

  // ------------------------------------------------------------------ slot

  Future<int> _currentSlot({bool refresh = false}) async {
    final fresh = DateTime.now().difference(_slotFetchedAt) < const Duration(seconds: 30);
    if (!refresh && _slot != null && fresh) return _slot!;
    final data = await _client.get('/data/user/slot') as Map<String, dynamic>;
    _slot = (data['slot_number'] as num).toInt();
    _slotFetchedAt = DateTime.now();
    return _slot!;
  }

  /// Runs [body] with the current slot, retrying once on SLOT_MISMATCH
  /// (the user switched characters on the device).
  Future<T> _withSlot<T>(Future<T> Function(int slot) body) async {
    try {
      return await body(await _currentSlot());
    } on Code27Exception catch (e) {
      if (e.code != 'SLOT_MISMATCH') rethrow;
      return body(await _currentSlot(refresh: true));
    }
  }

  // ---------------------------------------------------------------- health

  @override
  Future<HealthStatus> health() async {
    final sw = Stopwatch()..start();
    try {
      await _client.get('/auth/ping');
      final latency = sw.elapsed;
      final state = await _client.get('/data/user/device/state') as Map<String, dynamic>? ?? const {};
      final sys = await _client.get('/data/user/system') as Map<String, dynamic>? ?? const {};
      final name = (sys['username'] as String?)?.isNotEmpty == true ? ' as ${sys['username']}' : '';
      if (state['conversation_blocked'] == true) {
        final reason = state['locked'] == true
            ? 'device is locked'
            : state['screen_on'] == false
                ? 'screen is off'
                : (state['block_reason'] ?? 'conversation blocked');
        return HealthStatus(ok: true, message: 'Paired$name, but Codie can\'t talk: $reason', latency: latency);
      }
      return HealthStatus(ok: true, message: 'Connected to CODE27$name', latency: latency);
    } on CodieApiException catch (e) {
      return HealthStatus(ok: false, message: e.message);
    }
  }

  // ------------------------------------------------------------------ chat

  @override
  Stream<String> chatStream(CompanionRequest request) async* {
    final created = await _createTurn(request, speech: 'none');
    yield* _pollText(created);
  }

  @override
  Stream<ReplyEvent> converse(CompanionRequest request, {bool voice = false}) async* {
    // After a voice failure, skip voice briefly (so replies don't each wait
    // on a dead stream), then try again: failures are often momentary.
    final failedAt = _voiceFailedAt;
    if (failedAt != null && DateTime.now().difference(failedAt) > voiceRetryAfter) {
      _voiceUnavailable = null;
      _voiceFailedAt = null;
    }
    if (voice && _voiceUnavailable != null) yield ReplyVoiceUnavailable(_voiceUnavailable!);
    if (!voice || _voiceUnavailable != null) {
      yield* chatStream(request).map(ReplyText.new);
      return;
    }

    // output.speech = client: CODE27 streams Codie's real voice to this
    // phone over the turn's audio WebSocket. Nothing plays on the device.
    final created = await _createTurn(request, speech: 'client');
    final turnId = created['turn_id'] as String;
    final Code27TurnAudio audio;
    try {
      final path = '/v1/ws/chat/turns/$turnId/audio';
      audio = await Code27TurnAudio.connect(
        uri: await _client.wsUri(path),
        signedHeaders: _client.signedGet(path),
        connector: wsConnector ?? _client.wsConnector,
      );
    } on CodieApiException catch (e) {
      // Don't leave a turn waiting for an audio client that never comes.
      await _cancelTurn(turnId);
      _voiceUnavailable = "Codie's voice stream isn't available (${e.cause ?? e.message}).";
      _voiceFailedAt = DateTime.now();
      if (kDebugMode) debugPrint('[voice] stream failed for turn $turnId: ${e.cause ?? e.message}');
      yield ReplyVoiceUnavailable(_voiceUnavailable!);
      yield* chatStream(request).map(ReplyText.new);
      return;
    }

    // Merge text polling and audio segments into one ordered event stream.
    final out = StreamController<ReplyEvent>();
    var open = 2;
    void done() {
      if (--open == 0) out.close();
    }

    final textSub = _pollText(created).listen(
      (t) => out.add(ReplyText(t)),
      onError: (Object e) {
        out.addError(e);
        audio.cancel();
      },
      onDone: done,
    );
    final audioSub = audio.segments.listen(
      (seg) => out.add(ReplyAudio(seg)),
      onError: (Object _) {}, // voice is best-effort; text still arrives
      onDone: done,
    );
    out.onCancel = () async {
      await textSub.cancel();
      await audioSub.cancel();
      await audio.cancel();
    };
    yield* out.stream;
  }

  /// Set when the voice WebSocket fails, so the next replies don't each wait
  /// on it; cleared [voiceRetryAfter] later.
  String? _voiceUnavailable;
  DateTime? _voiceFailedAt;
  static const voiceRetryAfter = Duration(minutes: 1);

  /// Injectable for tests.
  WsConnector? wsConnector;

  Future<Map<String, dynamic>> _createTurn(CompanionRequest request, {required String speech}) =>
      _withSlot((slot) async => await _client.post('/data/user/chat/turns', {
            'request_id': _uuid.v4(),
            'slot': slot,
            'input': {'type': 'text', 'text': renderPromptText(request)},
            'output': {'speech': speech},
            'retention': retentionFor(request.intent),
            // Interjections shouldn't cut Codie off mid-sentence.
            'interrupt': request.intent != CompanionIntent.interjection,
          }) as Map<String, dynamic>);

  Future<void> _cancelTurn(String turnId) async {
    try {
      await _client.post('/data/user/chat/turns/$turnId/cancel');
    } catch (_) {}
  }

  /// Polls the turn and emits the growing `assistant_text` until terminal.
  Stream<String> _pollText(Map<String, dynamic> created) async* {
    final turnId = created['turn_id'] as String;
    var emitted = 0;
    var turn = created;
    final deadline = DateTime.now().add(const Duration(minutes: 3));
    while (true) {
      final reply = turn['assistant_text'] as String? ?? '';
      if (reply.length > emitted) {
        yield reply.substring(emitted);
        emitted = reply.length;
      }
      final state = turn['state'] as String? ?? '';
      if (state == 'failed') throw _turnError(turn);
      if (_terminalTurn.contains(state)) return;
      if (DateTime.now().isAfter(deadline)) {
        throw Code27Exception('TIMEOUT', 'Codie took too long to reply.');
      }
      await Future<void>.delayed(pollInterval);
      turn = await _client.get('/data/user/chat/turns/$turnId') as Map<String, dynamic>;
    }
  }

  Code27Exception _turnError(Map<String, dynamic> turn) {
    final err = turn['error'] as Map<String, dynamic>?;
    final code = err?['code'] as String?;
    return Code27Exception(code, err?['message'] as String? ?? 'Codie could not reply (${code ?? 'failed'}).');
  }

  /// What the device should remember. User-initiated talk feeds Codie's
  /// long-term memory and diary; app-generated prompts don't clutter it.
  static String retentionFor(CompanionIntent intent) => switch (intent) {
        CompanionIntent.chat || CompanionIntent.askAboutSelection => 'full',
        CompanionIntent.interjection => 'chat',
        CompanionIntent.summarizeMemories => 'none',
      };

  /// CODE27 turns accept only a text input (≤16000 chars), so book context
  /// is folded into the message. Codie keeps its own chat history, so the
  /// in-app history is not resent.
  static String renderPromptText(CompanionRequest r, {int maxChars = 16000}) {
    final b = StringBuffer();
    final title = r.bookTitle;
    if (title != null && title.isNotEmpty) {
      b.write('[We are reading "$title"');
      if (r.bookAuthor?.isNotEmpty == true) b.write(' by ${r.bookAuthor}');
      if (r.locationLabel?.isNotEmpty == true) b.write(', currently at ${r.locationLabel}');
      b.writeln(']');
    }
    if (r.memories.isNotEmpty) {
      b.writeln('[Things we noticed earlier in this book: ${r.memories.join(' / ')}]');
    }
    final recent = r.recentText?.trim();
    final includeRecent = recent != null &&
        recent.isNotEmpty &&
        (r.intent == CompanionIntent.interjection || r.intent == CompanionIntent.summarizeMemories);
    final head = b.toString();
    final tail = r.message;
    if (includeRecent) {
      final budget = maxChars - head.length - tail.length - 40;
      final clipped = recent.length > budget && budget > 0 ? recent.substring(recent.length - budget) : recent;
      return '$head[Recent text]\n$clipped\n[/Recent text]\n\n$tail';
    }
    final all = '$head$tail';
    return all.length <= maxChars ? all : all.substring(0, maxChars);
  }

  // ---------------------------------------------------------------- avatar

  @override
  Future<Uint8List?> avatarImage() async {
    try {
      final slot = await _client.get('/data/user/slot') as Map<String, dynamic>;
      final slotNo = (slot['slot_number'] as num?)?.toInt();
      final cloth = (slot['selected_cloth'] as num?)?.toInt();
      if (slotNo == null) return null;
      if (cloth != null) {
        final custom = await _client.getBytes('/data/user/character/outfit/thumbnail',
            query: {'slot_number': slotNo, 'cloth_number': cloth});
        if (custom != null && custom.isNotEmpty) return custom;
      }
      final manifest =
          await _client.get('/resources/system/original-portraits/manifest') as Map<String, dynamic>?;
      final portraits = (manifest?['portraits'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      final forSlot = portraits.where((p) => p['slot_number'] == slotNo).toList();
      if (forSlot.isEmpty) return null;
      final match = forSlot.firstWhere((p) => p['cloth_id'] == cloth, orElse: () => forSlot.first);
      final path = (match['portrait_path'] ?? match['filename']) as String?;
      if (path == null) return null;
      return await _client.getBytes('/resources/system/assets/original-portraits/$path');
    } on CodieApiException {
      return null;
    }
  }

  @override
  Future<CompanionPresence> presence() async {
    try {
      final data = await _client.get('/data/user/conversation/state') as Map<String, dynamic>;
      return switch (data['state']) {
        'Recording' => CompanionPresence.listening,
        'Thinking' => CompanionPresence.thinking,
        'Working' => CompanionPresence.working,
        'Talking' => CompanionPresence.talking,
        'Error' => CompanionPresence.error,
        _ => CompanionPresence.idle,
      };
    } on CodieApiException {
      return CompanionPresence.offline;
    }
  }

  @override
  void dispose() => _client.close();
}
