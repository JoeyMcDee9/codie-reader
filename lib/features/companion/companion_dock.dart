import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../integrations/codie/codie_api.dart';
import '../../integrations/codie/codie_providers.dart';
import '../narration/voice_player.dart';
import 'avatar_panel.dart';
import 'companion_session.dart';

/// The strip under the book: Codie's portrait on the left, her latest words
/// (interjections, chat replies, answers about a selection) on the right,
/// streaming in as they arrive.
///
/// It always has the same height. Resizing the reader above makes the EPUB
/// viewer lay the whole book out again, so the dock must never grow or shrink
/// with its content; long messages scroll inside it instead.
class CompanionDock extends ConsumerWidget {
  const CompanionDock({super.key, required this.bookId, required this.onOpenChat, this.quiet = false});

  final String bookId;
  final VoidCallback onOpenChat;
  final bool quiet;

  static const height = 128.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final state = ref.watch(companionSessionProvider(bookId));
    final presence = ref.watch(companionPresenceProvider).value ?? CompanionPresence.idle;
    final speaking = ref.watch(_speakingProvider).value ?? false;
    final latest = state.messages.where((m) => !m.fromUser).lastOrNull;
    final waiting = latest != null && latest.pending && latest.text.trim().isEmpty;
    final active = speaking ||
        waiting ||
        presence == CompanionPresence.talking ||
        presence == CompanionPresence.thinking ||
        presence == CompanionPresence.working;
    final (presenceText, presenceColor) = presenceLabel(speaking ? CompanionPresence.talking : presence);

    return Material(
      color: scheme.surfaceContainerLow,
      shape: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5))),
      // Not SafeArea: its bottom padding drops to zero while the keyboard is
      // open, which would resize the book and make the EPUB lose its page.
      // viewPadding ignores the keyboard, so the dock never changes size.
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(context).bottom),
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // ---- portrait
              GestureDetector(
                onTap: onOpenChat,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 82,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: active ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.6),
                      width: active ? 2.5 : 1,
                    ),
                    boxShadow: active
                        ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.35), blurRadius: 14)]
                        : const [],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Stack(fit: StackFit.expand, children: [
                      const CodiePortrait(),
                      Positioned(
                        right: 6,
                        bottom: 6,
                        child: Container(
                          width: 11,
                          height: 11,
                          decoration: BoxDecoration(
                            color: presenceColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // ---- latest words
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(
                    height: 30,
                    child: Row(children: [
                      Text('Codie', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      if (presenceText.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(presenceText, style: t.labelSmall?.copyWith(color: presenceColor)),
                      ],
                      if (latest != null) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _kindLabel(latest.kind),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                      if (quiet) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: 'Quiet mode',
                          child: Icon(Icons.notifications_off_outlined, size: 15, color: scheme.onSurfaceVariant),
                        ),
                      ],
                      const Spacer(),
                      if (speaking)
                        _DockButton(
                          icon: Icons.stop_circle_outlined,
                          tooltip: 'Stop speaking',
                          onPressed: () => ref.read(companionSessionProvider(bookId).notifier).stopSpeaking(),
                        )
                      else if (latest != null && !latest.pending && latest.text.isNotEmpty)
                        _DockButton(
                          icon: Icons.volume_up_outlined,
                          tooltip: latest.voice.isEmpty ? 'Read aloud' : "Replay Codie's voice",
                          onPressed: () => ref.read(companionSessionProvider(bookId).notifier).replay(latest),
                        ),
                      _DockButton(icon: Icons.chat_bubble_outline_rounded, tooltip: 'Chat', onPressed: onOpenChat),
                    ]),
                  ),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: onOpenChat,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8, top: 2),
                        child: _Body(latest: latest, waiting: waiting || (latest == null && state.thinking)),
                      ),
                    ),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  static String _kindLabel(MessageKind k) => switch (k) {
        MessageKind.interjection => '· while reading',
        MessageKind.selection => '· about your selection',
        MessageKind.chat => '· reply',
      };
}

class _Body extends StatelessWidget {
  const _Body({required this.latest, required this.waiting});
  final CompanionMessage? latest;
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final muted = t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, fontStyle: FontStyle.italic);
    if (waiting) return Text('Thinking…', style: muted);
    final m = latest;
    if (m == null) {
      return Text(
        "I'm reading along with you. Tap here to chat, or select some text and choose “Ask Codie”.",
        style: muted,
      );
    }
    // Newest text stays in view while a reply streams in; older lines
    // scroll up and can be scrolled back.
    // Short text starts at the top.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        reverse: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Align(
            alignment: Alignment.topLeft,
            child: Text(
              m.pending ? '${m.text} …' : m.text,
              style: t.bodyMedium?.copyWith(height: 1.35),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        visualDensity: VisualDensity.compact,
        iconSize: 20,
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon),
      );
}

/// Whether Codie's real voice is playing on this phone.
final _speakingProvider = StreamProvider.autoDispose<bool>((ref) async* {
  final player = ref.watch(voicePlayerProvider);
  yield player.isSpeaking;
  yield* player.speakingStream;
});
