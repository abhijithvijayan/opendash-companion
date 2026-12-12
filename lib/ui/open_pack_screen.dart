import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/catalog.dart';
import '../state/providers.dart';
import '../store/own_pack.dart';
import '../store/pack_handoff.dart';
import '../store/picture_set.dart';
import '../theme_pack/pack_format.dart';
import 'make_theme_screen.dart';
import 'pick.dart';
import 'theme_send.dart';

/// A pack checked here, its file, and why it cannot go, if it cannot.
typedef CheckedPack = ({Uint8List bytes, Pack? pack, List<String> refusals});

/// Reads and checks [bytes] as a pack: OpenDash's check, the scooter's build,
/// and the catalogue's withdrawn packs in [space].
Future<CheckedPack> checkPackFile(
  Uint8List bytes, {
  required String space,
  int? scooterBuild,
  bool fromGallery = false,
}) async {
  final r = await checkPackBytes(
    bytes,
    scooterBuild: scooterBuild,
    fromGallery: fromGallery,
  );
  final pack = r.pack;
  final withdrawn = pack == null
      ? null
      : CompanionCatalog.themeKeys.withdrawnWhy(
          sha: sha256Hex(bytes),
          space: space,
          id: pack.id,
          version: pack.version,
        );
  return (
    bytes: bytes,
    pack: pack,
    refusals: [
      if (withdrawn != null) 'Withdrawn by OpenDash: $withdrawn',
      for (final x in r.refusals) _where(x),
    ],
  );
}

String _where(PackRefusal r) {
  final plain = plainRefusal(r);
  return plain == r.message ? '${r.where}: ${r.message}' : plain;
}

/// A `.odtheme` the rider was given: read, checked, shown, and sent as one
/// of their own.
class OpenPackScreen extends ConsumerStatefulWidget {
  const OpenPackScreen({super.key, this.initial});

  /// A file to start from, in place of picking one.
  final Uint8List? initial;

  @override
  ConsumerState<OpenPackScreen> createState() => _OpenPackScreenState();
}

class _OpenPackScreenState extends ConsumerState<OpenPackScreen> {
  CheckedPack? _checked;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial case final b?) _open(b);
  }

  Future<void> _pick() async {
    final picked = await pickFileBytes(
      type: FileType.any,
      max: PackCore.maxBytes,
    );
    if (picked == null || !mounted) return;
    if (picked.error case final error?) {
      setState(() => _error = error);
      return;
    }
    if (picked.tooBig || picked.bytes == null) {
      setState(
        () => _error = 'A theme file is at most ${PackCore.maxBytes >> 20} MB; that one is larger.',
      );
      return;
    }
    await _open(picked.bytes!);
  }

  Future<void> _open(Uint8List bytes) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final build = ref.read(connectionProvider).status?.trustedBuild;
    final checked = await checkPackFile(
      bytes,
      space: 'local',
      scooterBuild: build,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _checked = checked;
    });
  }

  Future<void> _send() async {
    final c = _checked, pack = c?.pack;
    if (c == null || pack == null) return;
    // One the rider made here and saved is theirs; any other file is kept
    // apart from theirs.
    final own = isEditableOwnPack(pack);
    final file = PackFile(
      c.bytes,
      space: own ? 'local' : kOpenedFileSpace,
      sourceName: own ? 'Yours' : 'A theme file',
    );
    await sendPacks(context, ref, [
      (file: file, id: pack.id, version: pack.version, name: pack.name),
    ], tryIt: file.sha);
  }

  Future<void> _edit(Pack pack) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => MakeThemeScreen(editing: pack)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final c = _checked;
    return Scaffold(
      appBar: AppBar(title: const Text('Open a theme file')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'A theme someone sent you, as an .odtheme file. It is checked here before it is sent, and again on the scooter.',
            style: t.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          // The one thing to do until a file is open; then sending is.
          if (c == null)
            FilledButton.icon(
              key: const ValueKey('pick-pack'),
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('Pick a theme file'),
            )
          else
            OutlinedButton.icon(
              key: const ValueKey('pick-pack'),
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('Pick another'),
            ),
          if (_busy) ...[
            const SizedBox(height: 16),
            const Center(child: CircularProgressIndicator()),
          ],
          if (_error case final e?) ...[
            const SizedBox(height: 12),
            Text(e, style: TextStyle(color: cs.error)),
          ],
          if (c != null && !_busy) ...[
            const SizedBox(height: 16),
            if (c.pack case final pack?) PackDetails(pack: pack),
            if (c.refusals.isNotEmpty) ...[
              const SizedBox(height: 12),
              Card(
                key: const ValueKey('pack-refusals'),
                color: cs.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "This theme can't be sent",
                        style: t.textTheme.titleSmall?.copyWith(
                          color: cs.onErrorContainer,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final r in c.refusals.take(5))
                        Text(
                          '• $r',
                          style: TextStyle(color: cs.onErrorContainer),
                        ),
                      if (c.refusals.length > 5)
                        Text(
                          '…and ${c.refusals.length - 5} more.',
                          style: TextStyle(color: cs.onErrorContainer),
                        ),
                    ],
                  ),
                ),
              ),
            ] else ...[
              const SizedBox(height: 16),
              if (isEditableCompanionPack(c.pack!) || isEditablePictureSet(c.pack!)) ...[
                OutlinedButton.icon(
                  key: const ValueKey('edit-own-pack'),
                  onPressed: () => _edit(c.pack!),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit this theme'),
                ),
                const SizedBox(height: 8),
              ],
              FilledButton.icon(
                key: const ValueKey('send-pack'),
                onPressed: _send,
                icon: const Icon(Icons.send_rounded),
                label: const Text('Send to the scooter'),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// A pack's name, picture, sides and credits, as the rider decides by.
class PackDetails extends StatelessWidget {
  const PackDetails({super.key, required this.pack});
  final Pack pack;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(
      color: t.colorScheme.onSurfaceVariant,
    );
    final pictureKey =
        pack.preview ??
        pack.backgrounds
            .map(
              (b) => switch (b.dark) {
                PackImage(:final asset) => asset,
                _ => switch (b.light) {
                  PackImage(:final asset) => asset,
                  _ => null,
                },
              },
            )
            .nonNulls
            .firstOrNull;
    final picture = pictureKey == null ? null : pack.assets[pictureKey]?.data;
    final c = pack.credits;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (picture != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: AspectRatio(
              aspectRatio: 5 / 3,
              child: Image.memory(
                picture,
                fit: BoxFit.cover,
                cacheWidth: 800,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          ),
        const SizedBox(height: 10),
        Text(
          pack.name,
          key: const ValueKey('pack-name'),
          style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (pack.blurb.isNotEmpty)
          Text(pack.blurb, style: t.textTheme.bodyMedium),
        const SizedBox(height: 4),
        Text(
          '${switch (pack.appearance) {
            'dark' => 'Dark only',
            'light' => 'Light only',
            _ => 'Light and dark',
          }} · version ${pack.version}',
          style: muted,
        ),
        Text(
          'By ${c.author} · ${c.license}',
          key: const ValueKey('pack-credits'),
          style: muted,
        ),
        if (c.note.isNotEmpty) Text(c.note, style: muted),
        for (final p in c.thirdParty)
          Text(
            '${p.what}: ${p.author}, ${p.license}${p.url.isEmpty ? '' : ' (${p.url})'}',
            style: muted,
          ),
      ],
    );
  }
}
