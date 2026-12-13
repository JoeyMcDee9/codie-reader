import 'dart:typed_data';

/// Abstraction over the companion backend (the CODE27 device running Codie).
///
/// Every feature talks to the companion only through this interface, so the
/// transport or even the provider can be swapped without touching UI code.
/// Implementations: [Code27CodieApi] (real device), [MockCodieApi] (offline).
abstract interface class CodieApi {
  /// Reachability + readiness check used by Settings → "Test connection".
  Future<HealthStatus> health();

  /// The companion's reply as text only, emitted incrementally (each event
  /// is new text to append). Nothing is ever played on CODE27: the app is
  /// used away from the device.
  Stream<String> chatStream(CompanionRequest request);

  /// Like [chatStream], but with [voice] the companion's real voice is
  /// streamed to the phone as [ReplyAudio] segments alongside [ReplyText].
  /// If the voice stream can't be opened, emits [ReplyVoiceUnavailable] and
  /// continues text-only.
  Stream<ReplyEvent> converse(CompanionRequest request, {bool voice = false});

  /// Current character portrait (PNG/JPEG bytes), if available.
  Future<Uint8List?> avatarImage();

  /// What the companion is doing right now (drives the avatar indicator).
  Future<CompanionPresence> presence();

  void dispose();
}

enum CompanionPresence { idle, listening, thinking, working, talking, error, offline }

/// Why the companion is being asked something. Lets the backend (or the
/// prompt builder) tailor tone, length and what gets remembered.
enum CompanionIntent {
  /// User typed a free-form chat message.
  chat,

  /// User selected text and asked about it.
  askAboutSelection,

  /// Unprompted short reaction to recent reading.
  interjection,

  /// Summarize notable moments into long-term memories.
  summarizeMemories,
}

class ChatTurn {
  const ChatTurn({required this.fromUser, required this.text});
  final bool fromUser;
  final String text;
}

/// Everything the companion needs to answer with book awareness.
class CompanionRequest {
  const CompanionRequest({
    required this.intent,
    required this.message,
    this.bookTitle,
    this.bookAuthor,
    this.locationLabel,
    this.selectedText,
    this.recentText,
    this.memories = const [],
    this.history = const [],
  });

  final CompanionIntent intent;

  /// The instruction / user message (built by PromptBuilder).
  final String message;
  final String? bookTitle;
  final String? bookAuthor;

  /// Human readable position, e.g. "Chapter 3" or "Page 42 of 300".
  final String? locationLabel;
  final String? selectedText;

  /// Rolling buffer of recently read text.
  final String? recentText;
  final List<String> memories;

  /// Recent in-app conversation (backends with their own history may ignore it).
  final List<ChatTurn> history;
}

/// One piece of a streamed reply.
sealed class ReplyEvent {
  const ReplyEvent();
}

class ReplyText extends ReplyEvent {
  const ReplyText(this.delta);
  final String delta;
}

class ReplyAudio extends ReplyEvent {
  const ReplyAudio(this.segment);
  final VoiceSegment segment;
}

class ReplyVoiceUnavailable extends ReplyEvent {
  const ReplyVoiceUnavailable(this.reason);
  final String reason;
}

/// A playable chunk of the companion's real voice (MP3, WAV or Ogg Opus).
class VoiceSegment {
  const VoiceSegment({required this.bytes, required this.mimeType, this.sampleRate = 0, this.channels = 1});
  final Uint8List bytes;
  final String mimeType;
  final int sampleRate;
  final int channels;
}

class HealthStatus {
  const HealthStatus({required this.ok, this.message, this.latency});
  final bool ok;
  final String? message;
  final Duration? latency;
}

class CodieApiException implements Exception {
  CodieApiException(this.message, {this.cause});
  final String message;
  final Object? cause;

  @override
  String toString() => 'CodieApiException: $message';
}
