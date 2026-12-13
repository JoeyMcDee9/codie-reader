import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../integrations/codie/codie_api.dart';
import '../../integrations/codie/codie_providers.dart';

/// Codie's portrait from CODE27. The animated character itself is rendered
/// by CODE27 on its own screen.
class CodiePortrait extends ConsumerWidget {
  const CodiePortrait({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = ref.watch(avatarImageProvider);
    return image.when(
      loading: () => const ColoredBox(
        color: Colors.black12,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      error: (_, _) => const AvatarPlaceholder(),
      data: (bytes) => bytes == null
          ? const AvatarPlaceholder()
          : Image.memory(bytes,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const AvatarPlaceholder()),
    );
  }
}

/// Short label and colour for Codie's live state (shared with the chat header).
(String, Color) presenceLabel(CompanionPresence p) => switch (p) {
      CompanionPresence.talking => ('Talking', Colors.pinkAccent),
      CompanionPresence.thinking || CompanionPresence.working => ('Thinking', Colors.amber),
      CompanionPresence.listening => ('Listening', Colors.lightBlueAccent),
      CompanionPresence.error => ('Error', Colors.redAccent),
      CompanionPresence.offline => ('Offline', Colors.grey),
      CompanionPresence.idle => ('', Colors.greenAccent),
    };

class AvatarPlaceholder extends StatelessWidget {
  const AvatarPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primaryContainer, scheme.tertiaryContainer],
        ),
      ),
      child: Center(child: Icon(Icons.face_retouching_natural, size: 36, color: scheme.onPrimaryContainer)),
    );
  }
}
