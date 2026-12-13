import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_settings.dart';
import '../../integrations/codie/codie_providers.dart';
import '../companion/companion_session.dart';
import '../interjection/memory_repository.dart';

/// Developer tools for the open book (Settings → Developer mode): force an
/// interjection or memory summary, and watch the counters that decide when
/// Codie chimes in on its own.
class DevToolsSheet extends ConsumerStatefulWidget {
  const DevToolsSheet({super.key, required this.bookId, this.scroll});
  final String bookId;
  final ScrollController? scroll;

  static Future<void> show(BuildContext context, String bookId) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          maxChildSize: 0.95,
          builder: (_, scroll) => DevToolsSheet(bookId: bookId, scroll: scroll),
        ),
      );

  @override
  ConsumerState<DevToolsSheet> createState() => _DevToolsSheetState();
}

class _DevToolsSheetState extends ConsumerState<DevToolsSheet> {
  Timer? _tick;
  String? _status;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    // Counters (time since the last interjection) change continuously.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  CompanionSession get _session => ref.read(companionSessionProvider(widget.bookId).notifier);

  Future<void> _interjectNow() async {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context); // Close so the speech bubble is visible.
    messenger.showSnackBar(const SnackBar(content: Text('Asking Codie to chime in…'), duration: Duration(seconds: 2)));
    final error = await _session.interjectNow();
    if (error != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> _summarizeNow() async {
    setState(() {
      _working = true;
      _status = null;
    });
    final msg = await _session.summarizeNow();
    if (!mounted) return;
    setState(() {
      _working = false;
      _status = msg;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Keep the session alive and rebuild on its changes too.
    ref.watch(companionSessionProvider(widget.bookId));
    final snap = _session.devSnapshot();
    final e = snap.engine;
    final settings = ref.watch(settingsProvider);
    final real = ref.watch(usingRealCompanionProvider);
    final memories = ref.watch(_memoriesProvider(widget.bookId)).value ?? const [];
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;

    String dur(Duration d) => d.inMinutes > 0 ? '${d.inMinutes}m ${d.inSeconds % 60}s' : '${d.inSeconds}s';

    return ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
      Row(children: [
        Icon(Icons.developer_mode_rounded, color: scheme.primary),
        const SizedBox(width: 10),
        Text('Developer tools', style: t.titleLarge),
        const Spacer(),
        _Pill(label: real ? 'CODE27' : 'MOCK', color: real ? scheme.primary : scheme.outline),
      ]),
      const SizedBox(height: 16),
      Card(
        color: scheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Icon(Icons.schedule_rounded, color: scheme.onSecondaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Next automatic interjection',
                    style: t.labelMedium?.copyWith(color: scheme.onSecondaryContainer)),
                const SizedBox(height: 2),
                Text(e.nextInterjection, style: t.titleSmall?.copyWith(color: scheme.onSecondaryContainer)),
              ]),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: e.busy ? null : _interjectNow,
            icon: const Icon(Icons.bolt_rounded),
            label: const Text('Interject now'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton.tonalIcon(
            onPressed: _working ? null : _summarizeNow,
            icon: _working
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.bookmark_add_outlined),
            label: const Text('Save memories'),
          ),
        ),
      ]),
      if (_status != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(_status!, style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        ),
      const SizedBox(height: 20),
      _Section('Interjections', [
        ('Frequency', '${settings.interjectionFrequency.name} · every ${e.frequency.pages} pages, '
            '≥ ${e.frequency.minGap.inMinutes} min apart'),
        ('New pages since last', '${e.pagesSinceInterjection} of ${e.frequency.pages}'),
        ('Time since last', '${dur(e.sinceLastInterjection)} of ${e.frequency.minGap.inMinutes}m'),
        ('Warm-up pages left', '${e.warmupPagesLeft}'),
        ('Quiet mode', e.quiet ? 'on' : 'off'),
        ('Spoken aloud', settings.speakInterjections ? "yes (Codie's voice)" : 'no (text only)'),
        ('Last voice problem', snap.lastVoiceProblem ?? 'none'),
      ]),
      _Section('Memories', [
        ('New pages since summary', '${e.pagesSinceSummary} of ${e.summarizeEveryPages}'),
        ('Unsummarized text', '${snap.unsummarizedChars} chars (needs 200)'),
        ('Saved for this book', '${memories.length}'),
      ]),
      _Section('Reading context sent to Codie', [
        ('Pages in window', '${snap.trackedPages} (max 8)'),
        ('Recent text', '${snap.recentChars} chars (max 6000)'),
      ]),
      if (memories.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 6),
          child: Text('Saved memories', style: t.titleSmall),
        ),
        for (final m in memories)
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            child: ListTile(
              dense: true,
              title: Text(m.body),
              subtitle: m.location == null ? null : Text(m.location!),
              trailing: IconButton(
                tooltip: 'Forget',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => ref.read(memoryRepositoryProvider).delete(m.id),
              ),
            ),
          ),
      ],
    ]);
  }
}

final _memoriesProvider = StreamProvider.autoDispose.family(
  (ref, String bookId) => ref.watch(memoryRepositoryProvider).watch(bookId),
);

class _Section extends StatelessWidget {
  const _Section(this.title, this.rows);
  final String title;
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title.toUpperCase(), style: t.labelSmall?.copyWith(color: scheme.primary, letterSpacing: 1.1)),
            const SizedBox(height: 6),
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(k, style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant))),
                  const SizedBox(width: 12),
                  Flexible(child: Text(v, textAlign: TextAlign.end, style: t.bodyMedium)),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: color),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
        ),
      );
}
