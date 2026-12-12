import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../store/picture_import.dart';
import '../store/picture_set.dart' show kSetMaxPictures;
import 'pick.dart';
import 'report_actions.dart' show openUrl;

/// Where Make a theme brings pictures from. A provider, so tests set their own.
class PictureSources {
  const PictureSources({
    this.gallery = _gallery,
    this.zip = _zip,
    this.folder = pickFolderPath,
    this.inFolder = picturesInFolder,
  });
  final Future<({List<PickedBytes> files, int over})?> Function(int count) gallery;
  final Future<PickedBytes?> Function() zip;
  final Future<String?> Function() folder;
  final Future<PictureListing> Function(String path) inFolder;

  static Future<({List<PickedBytes> files, int over})?> _gallery(int count) =>
      pickPictureFiles(count: count, max: kPickedPictureMax);

  static Future<PickedBytes?> _zip() => pickFileBytes(
    type: FileType.custom,
    allowedExtensions: const ['zip'],
    max: kZipMaxBytes,
  );
}

final pictureSourcesProvider = Provider<PictureSources>(
  (ref) => const PictureSources(),
);

/// Pages to find pictures on, opened in the phone's browser: the page only,
/// never a file of it.
const kFindPictures = [
  ('NASA Image Library', 'https://images.nasa.gov', 'Public domain'),
  (
    'Wikimedia Commons',
    'https://commons.wikimedia.org',
    "Free licences: check each picture's page",
  ),
  (
    'Rockstar Games: GTA VI artwork and wallpapers',
    'https://www.rockstargames.com/VI/media/artwork-wallpapers',
    'For personal use',
  ),
];

enum PictureFrom { gallery, zip, folder, link }

/// Asks where pictures come from, unless [from] says, and brings in at
/// most [room] of them. Empty when the rider brought none.
Future<List<FoundPicture>> addPictures(
  BuildContext context,
  WidgetRef ref, {
  required int room,
  PictureFrom? from,
}) async {
  from ??= await showModalBottomSheet<PictureFrom>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              room == 1 ? 'Add 1 more picture' : 'Add up to $room pictures',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          for (final (from, icon, title, subtitle) in const [
            (PictureFrom.gallery, Icons.photo_library_outlined, 'Phone gallery', 'Photos on this phone'),
            (PictureFrom.zip, Icons.folder_zip_outlined, 'From a zip file', 'A wallpaper pack you downloaded'),
            (PictureFrom.folder, Icons.folder_open_outlined, 'From a folder', 'Pictures saved in one folder'),
            (PictureFrom.link, Icons.link_rounded, 'From a link', 'The web address of one picture'),
          ])
            ListTile(
              key: ValueKey('add-${from.name}'),
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(subtitle),
              onTap: () => Navigator.pop(context, from),
            ),
          const SizedBox(height: 8),
        ],
        ),
      ),
    ),
  );
  if (from == null || !context.mounted) return const [];
  final sources = ref.read(pictureSourcesProvider);
  void say(String text) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  switch (from) {
    case PictureFrom.gallery:
      final picked = await sources.gallery(room);
      if (picked == null) return const [];
      final out = [
        for (final f in picked.files)
          if (f.bytes case final b?) (name: f.name ?? 'Picture', bytes: b),
      ];
      final big = picked.files.where((f) => f.tooBig).length;
      final error = picked.files.map((f) => f.error).nonNulls.firstOrNull;
      if (picked.over > 0) {
        say('A theme holds up to $kSetMaxPictures pictures; ${picked.over} were left out.');
      } else if (big > 0) {
        say(big == 1 ? 'One picture is over 30 MB and was left out.' : '$big pictures are over 30 MB and were left out.');
      } else if (error != null) {
        say(error);
      }
      return out;
    case PictureFrom.zip:
      final picked = await sources.zip();
      if (picked == null) return const [];
      if (picked.tooBig) {
        say('That zip is over ${kZipMaxBytes >> 20} MB. Unzip it and pick the folder instead.');
        return const [];
      }
      final bytes = picked.bytes;
      if (bytes == null) {
        say(picked.error ?? 'That file could not be read.');
        return const [];
      }
      if (!context.mounted) return const [];
      final listing = await _reading(context, () => _zipOffThread(bytes));
      if (listing == null || !context.mounted) return const [];
      return _choose(context, listing, room);
    case PictureFrom.folder:
      final path = await sources.folder();
      if (path == null || !context.mounted) return const [];
      final listing = await _reading(context, () => sources.inFolder(path));
      if (listing == null || !context.mounted) return const [];
      return _choose(context, listing, room);
    case PictureFrom.link:
      final picture = await showDialog<FoundPicture>(
        context: context,
        builder: (_) => const _LinkDialog(),
      );
      return picture == null ? const [] : [picture];
  }
}

/// In a worker of its own: a closure here would carry the screen with it.
Future<PictureListing> _zipOffThread(Uint8List zip) =>
    Isolate.run(() => picturesInZip(zip));

/// [read] while a short wait is shown.
Future<PictureListing?> _reading(
  BuildContext context,
  Future<PictureListing> Function() read,
) async {
  final nav = Navigator.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            SizedBox(width: 16),
            Expanded(child: Text('Looking for pictures…')),
          ],
        ),
      ),
    ),
  );
  try {
    return await read();
  } catch (_) {
    return (pictures: const <FoundPicture>[], note: 'Those pictures could not be read.');
  } finally {
    nav.pop();
  }
}

Future<List<FoundPicture>> _choose(
  BuildContext context,
  PictureListing listing,
  int room,
) async {
  if (listing.pictures.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(listing.note ?? 'No pictures were found.')),
    );
    return const [];
  }
  return await Navigator.of(context).push<List<FoundPicture>>(
        MaterialPageRoute(
          builder: (_) => ChoosePicturesScreen(listing: listing, room: room),
        ),
      ) ??
      const [];
}

/// The pictures found in a zip or a folder, to pick up to [room] of.
class ChoosePicturesScreen extends StatefulWidget {
  const ChoosePicturesScreen({super.key, required this.listing, required this.room});
  final PictureListing listing;
  final int room;

  @override
  State<ChoosePicturesScreen> createState() => _ChoosePicturesScreenState();
}

class _ChoosePicturesScreenState extends State<ChoosePicturesScreen> {
  final _picked = <int>[];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final pictures = widget.listing.pictures;
    final full = _picked.length >= widget.room;
    return Scaffold(
      appBar: AppBar(title: const Text('Choose pictures')),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.room == 1 ? 'Pick 1 picture.' : 'Pick up to ${widget.room} pictures. Tap again to leave one out.',
                    style: t.textTheme.bodyMedium,
                  ),
                  if (widget.listing.note case final note?) ...[
                    const SizedBox(height: 4),
                    Text(note, style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 200,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.92,
              ),
              itemCount: pictures.length,
              itemBuilder: (context, i) {
                final n = _picked.indexOf(i);
                final on = n >= 0;
                return Semantics(
                  selected: on,
                  button: true,
                  label: pictures[i].name,
                  child: InkWell(
                    key: ValueKey('choose-$i'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: on || !full
                        ? () => setState(() => on ? _picked.remove(i) : _picked.add(i))
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.memory(
                                  pictures[i].bytes,
                                  fit: BoxFit.cover,
                                  cacheWidth: 360,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) => ColoredBox(
                                    color: cs.surfaceContainerHighest,
                                    child: const Icon(Icons.broken_image_outlined),
                                  ),
                                ),
                              ),
                              if (on)
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: cs.primary, width: 3),
                                  ),
                                ),
                              Positioned(
                                top: 6,
                                right: 6,
                                child: CircleAvatar(
                                  radius: 13,
                                  backgroundColor: on ? cs.primary : cs.surface.withValues(alpha: 0.8),
                                  child: on
                                      ? Text('${n + 1}', style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w700))
                                      : Icon(Icons.circle_outlined, size: 18, color: cs.outline),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(pictures[i].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: FilledButton.icon(
            key: const ValueKey('choose-add'),
            onPressed: _picked.isEmpty
                ? null
                : () => Navigator.pop(context, [for (final i in _picked) pictures[i]]),
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: Text(
              _picked.isEmpty
                  ? 'Pick pictures to add'
                  : _picked.length == 1
                  ? 'Add 1 picture'
                  : 'Add ${_picked.length} pictures',
            ),
          ),
        ),
      ),
    );
  }
}

class _LinkDialog extends ConsumerStatefulWidget {
  const _LinkDialog();

  @override
  ConsumerState<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends ConsumerState<_LinkDialog> {
  final _link = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _get() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final got = await fetchPictureFromLink(ref.read(httpProvider), _link.text);
    if (!mounted) return;
    if (got.picture case final p?) return Navigator.pop(context, p);
    setState(() {
      _busy = false;
      _error = got.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: const Text('Add a picture from a link'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Paste the address of one picture (it ends in .jpg, .png or .webp on most sites). The phone downloads it as a browser would.',
            style: t.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('link-field'),
            controller: _link,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: 'https://…',
              errorText: _error,
              errorMaxLines: 4,
            ),
            onSubmitted: (_) => _busy ? null : _get(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('link-get'),
          onPressed: _busy ? null : _get,
          child: _busy
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Get picture'),
        ),
      ],
    );
  }
}

/// Pages where pictures can be found, opened in the browser.
class FindPictures extends ConsumerWidget {
  const FindPictures({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Card(
      key: const ValueKey('find-pictures'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Find pictures', style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text(
              'Pictures you download are yours to use on your own scooter.',
              style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            for (final (i, (title, url, note)) in kFindPictures.indexed)
              InkWell(
                key: ValueKey('find-$i'),
                onTap: () => openUrl(context, ref, url),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: t.textTheme.bodyLarge),
                            Text(note, style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(Icons.open_in_new_rounded, size: 18, color: cs.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
