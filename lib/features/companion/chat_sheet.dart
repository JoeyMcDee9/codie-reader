import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../integrations/codie/codie_api.dart';
import '../../integrations/codie/codie_providers.dart';
import 'avatar_panel.dart';
import 'companion_session.dart';

/// Bottom sheet chat with the companion, scoped to the open book.
class ChatSheet extends ConsumerStatefulWidget {
  const ChatSheet({super.key, required this.bookId});
  final String bookId;

  static Future<void> show(BuildContext context, String bookId) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => FractionallySizedBox(heightFactor: 0.8, child: ChatSheet(bookId: bookId)),
      );

  @override
  ConsumerState<ChatSheet> createState() => _ChatSheetState();
}

class _ChatSheetState extends ConsumerState<ChatSheet> {
  final _input = TextEditingController();

  static const _starters = [
    'What do you think so far?',
    'Who is your favourite character?',
    'Sum up what just happened',
    'What do you think happens next?',
  ];

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _send([String? preset]) {
    final text = preset ?? _input.text;
    if (text.trim().isEmpty) return;
    _input.clear();
    ref.read(companionSessionProvider(widget.bookId).notifier).sendChat(text);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(companionSessionProvider(widget.bookId));
    final session = ref.read(companionSessionProvider(widget.bookId).notifier);
    final messages = state.messages.reversed.toList();
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(children: [
        const _ChatHeader(),
        const Divider(height: 1),
        Expanded(
          child: messages.isEmpty
              ? _EmptyChat(onPick: _send, starters: _starters)
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  itemCount: messages.length,
                  itemBuilder: (_, i) {
                    final m = messages[i];
                    // Group consecutive messages from the same side.
                    final newer = i > 0 ? messages[i - 1] : null;
                    final lastInGroup = newer == null || newer.fromUser != m.fromUser;
                    return _MessageBubble(
                      message: m,
                      tail: lastInGroup,
                      onSpeak: () => session.replay(m),
                    );
                  },
                ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          child: state.thinking ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(width: double.infinity),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  textInputAction: TextInputAction.send,
                  textCapitalization: TextCapitalization.sentences,
                  onSubmitted: (_) => _send(),
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    hintText: 'Talk to Codie…',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                    enabledBorder:
                        OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(28),
                      borderSide: BorderSide(color: scheme.primary, width: 1.5),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(minimumSize: const Size(50, 50)),
                tooltip: 'Send',
                onPressed: state.thinking ? null : _send,
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _ChatHeader extends ConsumerWidget {
  const _ChatHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = ref.watch(avatarImageProvider).value;
    final presence = ref.watch(companionPresenceProvider).value ?? CompanionPresence.idle;
    final real = ref.watch(usingRealCompanionProvider);
    final (label, color) = presenceLabel(presence);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Row(children: [
        Stack(clipBehavior: Clip.none, children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: scheme.primaryContainer,
            child: ClipOval(
              child: SizedBox.expand(
                child: image == null
                    ? const AvatarPlaceholder()
                    : Image.memory(image, fit: BoxFit.cover, alignment: Alignment.topCenter, gaplessPlayback: true),
              ),
            ),
          ),
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surfaceContainerLow, width: 2),
              ),
            ),
          ),
        ]),
        const SizedBox(width: 12),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Codie', style: t.titleMedium),
          Text(
            !real ? 'Offline companion (mock)' : (label.isEmpty ? 'Here with you' : label),
            style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ]),
      ]),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.onPick, required this.starters});
  final void Function(String) onPick;
  final List<String> starters;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.forum_rounded, size: 40, color: scheme.primary),
          const SizedBox(height: 12),
          Text('Talk about the book', style: t.titleMedium),
          const SizedBox(height: 4),
          Text('Or select text in the book and tap “Ask Codie”.',
              textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in starters) ActionChip(label: Text(s), onPressed: () => onPick(s)),
            ],
          ),
        ]),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.tail, required this.onSpeak});
  final CompanionMessage message;
  final bool tail;
  final VoidCallback onSpeak;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final mine = message.fromUser;
    final thought = message.kind == MessageKind.interjection;
    final bg = mine
        ? scheme.primary
        : thought
            ? scheme.tertiaryContainer
            : scheme.surfaceContainerHighest;
    final fg = mine
        ? scheme.onPrimary
        : thought
            ? scheme.onTertiaryContainer
            : scheme.onSurface;
    const r = Radius.circular(20);
    const small = Radius.circular(6);
    final radius = BorderRadius.only(
      topLeft: r,
      topRight: r,
      bottomLeft: !mine && tail ? small : r,
      bottomRight: mine && tail ? small : r,
    );
    final text = message.pending && message.text.isEmpty ? '…' : message.text;

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
        child: Padding(
          padding: EdgeInsets.only(top: 2, bottom: tail ? 10 : 2),
          child: DecoratedBox(
            decoration: BoxDecoration(color: bg, borderRadius: radius),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if (thought || (mine && message.kind == MessageKind.selection))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4, right: 8),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(thought ? Icons.auto_awesome_rounded : Icons.format_quote_rounded,
                          size: 13, color: fg.withValues(alpha: 0.7)),
                      const SizedBox(width: 4),
                      Text(thought ? 'Thought while reading' : 'About a passage',
                          style: t.labelSmall?.copyWith(color: fg.withValues(alpha: 0.7))),
                    ]),
                  ),
                Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                    child: Text(
                      text,
                      style: t.bodyMedium?.copyWith(
                        color: fg,
                        height: 1.35,
                        fontStyle: message.kind == MessageKind.selection && mine ? FontStyle.italic : null,
                      ),
                    ),
                  ),
                  if (!mine && !message.pending && message.text.isNotEmpty)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      color: fg.withValues(alpha: 0.75),
                      tooltip: message.voice.isNotEmpty ? "Replay Codie's voice" : 'Read aloud',
                      icon: Icon(message.voice.isNotEmpty ? Icons.graphic_eq_rounded : Icons.volume_up_outlined,
                          size: 18),
                      onPressed: onSpeak,
                    )
                  else
                    const SizedBox(width: 8),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
