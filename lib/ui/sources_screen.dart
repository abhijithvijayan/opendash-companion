import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/catalog.dart';
import '../state/providers.dart';
import '../state/theme_store.dart';
import '../store/pack_handoff.dart';
import '../store/sources.dart';
import '../store/store_book.dart';
import '../store/theme_updates.dart';
import 'open_pack_screen.dart';
import 'theme_send.dart';
import 'widgets.dart';

/// Where themes come from besides OpenDash itself: the gallery (once it is
/// published), sources OpenDash recommends, and those the rider adds.
/// Fetched when opened; nothing reaches the scooter until the rider sends it.
class SourcesScreen extends ConsumerStatefulWidget {
  const SourcesScreen({super.key});

  @override
  ConsumerState<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends ConsumerState<SourcesScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(sourcesProvider.notifier).refreshAll());
  }

  Future<void> _add({SourceLink? given, bool recommended = false}) async {
    final link = given ?? await showDialog<SourceLink>(context: context, builder: (_) => const _AddSourceDialog());
    if (link == null || !mounted) return;
    final keys = CompanionCatalog.themeKeys;
    final flag = keys.flagFor(link.url, link.key);
    if (flag != null) {
      final go = await confirm(context,
          title: 'OpenDash warns about this source', body: '${flag.reason}\n\nAdd it anyway?', confirm: 'Add anyway', danger: true);
      if (!go || !mounted) return;
    }
    final book = ref.read(storeBookProvider);
    final vouched = recommended || keys.recommends(link.url, link.key) || isGallery(StoredSource(url: link.url, key: link.key, name: ''));
    if (!vouched && !book.trustWarned) {
      final go = await confirm(context, title: 'Add a source you trust', body: kSourceTrustWarning, confirm: 'Add');
      if (!go || !mounted) return;
      await book.setTrustWarned();
    }
    final why = await ref.read(sourcesProvider.notifier).add(link);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why ?? 'Added.')));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final state = ref.watch(sourcesProvider);
    final updates = ref.watch(themeUpdatesProvider);
    final keys = CompanionCatalog.themeKeys;
    final recommended = [
      for (final r in keys.recommended)
        if (!state.sources.any((s) => s.url == r.url && s.key == r.key)) r,
    ];
    final muted = t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    // The gallery's themes are on the Themes tab; here only while it has an
    // update to send.
    final shown = [
      for (final s in state.sources)
        if (!isGallery(s) || updates.any((u) => u.source.sourceId == s.sourceId)) s,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Theme sources'), actions: [
        if (state.refreshing) const Padding(padding: EdgeInsets.all(16), child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('add-source'),
        onPressed: () => _add(),
        icon: const Icon(Icons.add_link_rounded),
        label: const Text('Add a source'),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
        Text('A source is a list of themes another rider publishes. Each theme is checked on this phone, '
            'and again on the scooter, before it is used.', style: muted),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          Card(
            key: const ValueKey('no-sources'),
            child: ListTile(
              leading: Icon(Icons.travel_explore_rounded, color: cs.primary),
              title: const Text('No sources yet'),
              subtitle: const Text("The OpenDash gallery's themes are already on the Themes tab. "
                  'To add more, tap Add a source and paste the link its publisher gave you.'),
            ),
          ),
        for (final s in shown)
          _SourceCard(
            source: s,
            error: state.errors[s.sourceId],
            updates: updates.where((u) => u.source.sourceId == s.sourceId).length,
          ),
        if (recommended.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Recommended', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          for (final r in recommended)
            Card(
              child: ListTile(
                key: ValueKey('recommended-${r.url}'),
                title: Text(r.name),
                subtitle: r.blurb.isEmpty ? null : Text(r.blurb),
                trailing: TextButton(
                  onPressed: () => _add(given: (url: r.url, key: r.key, name: r.name), recommended: true),
                  child: const Text('Add'),
                ),
              ),
            ),
        ],
      ]),
    );
  }
}

class _SourceCard extends ConsumerWidget {
  const _SourceCard({required this.source, required this.error, required this.updates});
  final StoredSource source;
  final String? error;
  final int updates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final keys = CompanionCatalog.themeKeys;
    final flag = keys.flagFor(source.url, source.key);
    final ask = flagToAsk(source, keys, ref.read(storeBookProvider), DateTime.now());
    final index = keptIndex(source);
    final count = index?.packs.where((p) => keys.withdrawnEntry(p, spaceOf(source.key)) == null).length;
    final gallery = isGallery(source);
    return Card(
      key: ValueKey('source-${source.url}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          title: Text(gallery ? 'OpenDash gallery' : source.name),
          subtitle: Text([
            Uri.parse(source.url).host,
            if (count != null) '$count ${count == 1 ? 'theme' : 'themes'}',
          ].join(' · ')),
          trailing: updates == 0
              ? const Icon(Icons.chevron_right_rounded)
              : Badge(key: const ValueKey('updates-badge'), label: Text('$updates'), child: const Icon(Icons.chevron_right_rounded)),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SourcePacksScreen(sourceId: source.sourceId))),
        ),
        if (error != null)
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: Text(error!, style: t.textTheme.bodySmall?.copyWith(color: cs.error))),
        if (ask != null)
          Padding(
            key: const ValueKey('flag-ask'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('OpenDash warns about this source: ${ask.reason}', style: t.textTheme.bodyMedium?.copyWith(color: cs.error)),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: () => removeSource(context, ref, source), child: const Text('Remove')),
                TextButton(onPressed: () => ref.read(sourcesProvider.notifier).keepFlagged(source, ask), child: const Text('Keep')),
              ]),
            ]),
          )
        else if (flag != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text('Flagged by OpenDash: ${flag.reason} No updates from it until the flag goes.',
                style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
      ]),
    );
  }
}

/// Asks, then removes [s] from this phone, its themes too if the rider says.
Future<void> removeSource(BuildContext context, WidgetRef ref, StoredSource s) async {
  final forget = await showDialog<bool>(context: context, builder: (_) => _RemoveDialog(name: s.name));
  if (forget == null) return;
  await ref.read(sourcesProvider.notifier).remove(s, forgetThemes: forget);
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Removed. Its themes stay on the scooter.')));
}

class _RemoveDialog extends StatefulWidget {
  const _RemoveDialog({required this.name});
  final String name;

  @override
  State<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends State<_RemoveDialog> {
  bool _forget = false;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Remove ${widget.name}?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('This phone stops fetching it. Themes already on the scooter stay there; remove them on the scooter, '
              'in Settings, Display.'),
          CheckboxListTile(
            key: const ValueKey('forget-themes'),
            contentPadding: EdgeInsets.zero,
            value: _forget,
            onChanged: (v) => setState(() => _forget = v ?? false),
            title: const Text('Also forget its themes on this phone'),
            subtitle: const Text('No more update notices for them'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(key: const ValueKey('confirm-remove'), onPressed: () => Navigator.pop(context, _forget), child: const Text('Remove')),
        ],
      );
}

class _AddSourceDialog extends StatefulWidget {
  const _AddSourceDialog();

  @override
  State<_AddSourceDialog> createState() => _AddSourceDialogState();
}

class _AddSourceDialogState extends State<_AddSourceDialog> {
  final _link = TextEditingController(), _key = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    _key.dispose();
    super.dispose();
  }

  void _done() {
    final l = parseSourceLink(_link.text, key: _key.text.trim().isEmpty ? null : _key.text);
    if (l == null) {
      setState(() => _error = 'Paste the source link you were given, or its https address and its key.');
      return;
    }
    Navigator.pop(context, l);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Add a source'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              key: const ValueKey('source-link'),
              controller: _link,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Source link or address', hintText: 'opendash-source:… or https://…'),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('source-key'),
              controller: _key,
              decoration: const InputDecoration(labelText: 'Key (if not in the link)'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(key: const ValueKey('source-add'), onPressed: _done, child: const Text('Add')),
        ],
      );
}

/// One source's themes, each with its preview, sent one at a time.
class SourcePacksScreen extends ConsumerStatefulWidget {
  const SourcePacksScreen({super.key, required this.sourceId});
  final String sourceId;

  @override
  ConsumerState<SourcePacksScreen> createState() => _SourcePacksScreenState();
}

class _SourcePacksScreenState extends ConsumerState<SourcePacksScreen> {
  String? _busy;

  Future<void> _send(StoredSource s, IndexPack p) async {
    setState(() => _busy = p.id);
    try {
      final bytes = await fetchPack(ref.read(httpProvider), p);
      if (!mounted) return;
      if (bytes == null) return _say("${p.name} didn't arrive whole, or isn't the file the source lists. Try again later.");
      final space = spaceOf(s.key);
      final gallery = isGallery(s);
      final checked = await checkPackFile(bytes, space: space, scooterBuild: ref.read(connectionProvider).status?.trustedBuild, fromGallery: gallery);
      if (!mounted) return;
      final pack = checked.pack;
      final refusals = [
        if (pack != null && (pack.id != p.id || pack.version != p.version)) "The file is not the theme the source's list names.",
        ...checked.refusals,
      ];
      if (pack == null || refusals.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text("${p.name} can't be sent"),
            content: Text(refusals.take(5).join('\n\n')),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
          ),
        );
        return;
      }
      final file = PackFile(bytes, space: space, sourceName: s.name);
      // A gallery pack goes with the gallery's signed index: the scooter
      // checks the signature and only then calls the pack the gallery's.
      final json = s.indexJson, sig = s.indexSig;
      await sendPacks(context, ref, [(file: file, id: pack.id, version: pack.version, name: pack.name)],
          tryIt: file.sha, galleryIndex: gallery && json != null && sig != null ? (json: json, sig: sig) : null);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final s = ref.watch(sourcesProvider).sources.where((x) => x.sourceId == widget.sourceId).firstOrNull;
    if (s == null) return Scaffold(appBar: AppBar(), body: const SizedBox());
    final keys = CompanionCatalog.themeKeys;
    final space = spaceOf(s.key);
    final index = keptIndex(s);
    final scooter = ref.watch(scooterKeyProvider);
    final book = ref.read(storeBookProvider);
    final sent = scooter == null ? const <String, SentPack>{} : book.sentTo(scooter);
    final build = ref.watch(connectionProvider).status?.trustedBuild;
    // A beta theme only to a rider on the beta channel, as on the scooter.
    final beta = ref.watch(betaChannelProvider);
    final packs = [
      for (final p in index?.packs ?? const <IndexPack>[])
        if (keys.withdrawnEntry(p, space) == null && (beta || !p.beta)) p,
    ];
    final gallery = isGallery(s);
    return Scaffold(
      appBar: AppBar(title: Text(gallery ? 'OpenDash gallery' : s.name), actions: [
        if (!gallery)
          IconButton(
            key: const ValueKey('remove-source'),
            tooltip: 'Remove this source',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () async {
              await removeSource(context, ref, s);
              if (context.mounted && !ref.read(sourcesProvider).sources.any((x) => x.sourceId == s.sourceId)) Navigator.pop(context);
            },
          ),
      ]),
      body: index == null
          ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text("This source's list hasn't been fetched yet.")))
          : ListView(padding: const EdgeInsets.all(16), children: [
              if (keys.flagFor(s.url, s.key) case final f?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('Flagged by OpenDash: ${f.reason}', style: t.textTheme.bodyMedium?.copyWith(color: cs.error)),
                ),
              if (packs.isEmpty) const Text('No themes here yet.'),
              for (final p in packs)
                _PackCard(
                  pack: p,
                  had: sent['$space/${p.id}'],
                  tooNew: build != null && p.minOpenDash != null && build < p.minOpenDash!,
                  busy: _busy == p.id,
                  onSend: _busy == null ? () => _send(s, p) : null,
                ),
            ]),
    );
  }
}

class _PackCard extends ConsumerWidget {
  const _PackCard({required this.pack, required this.had, required this.tooNew, required this.busy, required this.onSend});
  final IndexPack pack;
  final SentPack? had;
  final bool tooNew, busy;
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final preview = pack.preview == null ? null : ref.watch(previewProvider(pack.preview!)).value;
    final update = had != null && pack.version > had!.version;
    final current = had != null && pack.version <= had!.version;
    return Card(
      key: ValueKey('pack-${pack.id}'),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 5 / 3,
          child: preview == null
              ? Container(color: cs.surfaceContainerHighest, alignment: Alignment.center, child: Text(pack.name, style: t.textTheme.titleMedium))
              : Image.memory(preview, fit: BoxFit.cover, cacheWidth: 800, errorBuilder: (_, _, _) => const SizedBox()),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(pack.beta ? '${pack.name} · Beta' : pack.name, style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              if (update) Chip(key: const ValueKey('pack-update'), label: Text('Update: v${pack.version}')),
              if (current) Text('Sent', style: t.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
            ]),
            if (pack.blurb.isNotEmpty) Text(pack.blurb),
            Text('Version ${pack.version} · ${(pack.bytes / 1024).ceil()} KB', style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 8),
            if (tooNew)
              Text('Needs a newer OpenDash than the one on the scooter.', style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))
            else
              FilledButton.tonalIcon(
                key: ValueKey('send-${pack.id}'),
                onPressed: onSend,
                icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded),
                label: Text(update ? 'Send the update' : current ? 'Send again' : 'Send to the scooter'),
              ),
          ]),
        ),
      ]),
    );
  }
}
