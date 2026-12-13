import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'codie_api.dart';

/// Offline stand-in for CODE27. Used in tests and whenever
/// "Use offline mock companion" is enabled in Settings.
class MockCodieApi implements CodieApi {
  MockCodieApi({this.tokenDelay = const Duration(milliseconds: 25)});

  final Duration tokenDelay;
  final _rng = Random();
  final List<CompanionRequest> requests = [];

  @override
  Future<HealthStatus> health() async => const HealthStatus(ok: true, message: 'Mock companion is online');

  @override
  Stream<String> chatStream(CompanionRequest request) async* {
    requests.add(request);
    final reply = _replyFor(request);
    for (final word in reply.split(' ')) {
      if (tokenDelay > Duration.zero) await Future<void>.delayed(tokenDelay);
      yield '$word ';
    }
  }

  @override
  Stream<ReplyEvent> converse(CompanionRequest request, {bool voice = false}) async* {
    if (voice) yield const ReplyVoiceUnavailable('The mock companion has no voice.');
    yield* chatStream(request).map(ReplyText.new);
  }

  String _replyFor(CompanionRequest r) {
    switch (r.intent) {
      case CompanionIntent.askAboutSelection:
        final sel = r.selectedText ?? '';
        final short = sel.length > 60 ? '${sel.substring(0, 60)}…' : sel;
        return 'Ooh, "$short" — I think the author is hinting at something here. What did you make of it?';
      case CompanionIntent.interjection:
        const lines = [
          'Wait, did you catch that? I have a feeling this matters later.',
          'Hehe, this part reminds me of something we read earlier!',
          "I'm totally invested now. Keep going!",
          "Hmm, I don't trust that character one bit.",
        ];
        final memory = r.memories.isNotEmpty ? ' Remember: ${r.memories.last}' : '';
        return lines[_rng.nextInt(lines.length)] + memory;
      case CompanionIntent.summarizeMemories:
        final text = (r.recentText ?? '').trim();
        final snippet = text.length > 80 ? text.substring(0, 80) : text;
        return snippet.isEmpty ? 'Nothing notable yet.' : 'We read about: $snippet';
      case CompanionIntent.chat:
        return 'I hear you! (${r.bookTitle ?? 'no book open'}) — this is the mock companion; '
            'pair with CODE27 in Settings for the real me.';
    }
  }

  @override
  Future<Uint8List?> avatarImage() async => null;

  @override
  Future<CompanionPresence> presence() async => CompanionPresence.idle;

  @override
  void dispose() {}
}
