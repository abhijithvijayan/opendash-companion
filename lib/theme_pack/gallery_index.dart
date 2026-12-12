// Copied from OpenDash's lib/theme_pack/gallery_index.dart by tool/theme_pack_sync.dart. Do not edit.
// The signed index of the gallery (and of any source in the same format),
// shared with the companion: it keeps a verbatim copy of this folder. Pure
// Dart; the signature is checked by the caller with the key it pins.

import 'dart:convert';

import 'core_data.dart';

/// One pack an index lists.
class GalleryEntry {
  const GalleryEntry({
    required this.id,
    required this.version,
    required this.name,
    required this.blurb,
    required this.author,
    required this.appearance,
    required this.sha256,
    required this.bytes,
    required this.url,
    required this.preview,
    this.previewSha256,
    required this.minOpenDash,
    this.beta = false,
    required this.kind,
    this.pictures = 0,
  });

  /// How many pictures the pack offers as backgrounds; 0 where the index
  /// does not say.
  final int pictures;

  final String id, name, blurb, author, sha256, url, kind;

  /// `dark`, `light` or `both`; `both` when the index does not say.
  final String appearance;
  final int version, bytes, minOpenDash;

  /// Shown only to riders on OpenDash's beta channel.
  final bool beta;

  /// Relative to the index, or an https address; null for none.
  final String? preview;

  /// The preview's SHA-256: a preview is shown only when its bytes match,
  /// so what a reader decodes is covered by the index's signature.
  final String? previewSha256;

  /// The card's word for a one-sided pack, else null.
  String? get sideLabel => switch (appearance) {
        'dark' => 'Dark only',
        'light' => 'Light only',
        _ => null,
      };
}

/// A read index: what is listed, and how many entries were skipped (an
/// unknown `kind`, or an entry this build cannot read).
class GalleryIndex {
  const GalleryIndex({required this.format, required this.name, required this.issued, required this.packs, this.skipped = 0});
  final int format, issued, skipped;
  final String name;
  final List<GalleryEntry> packs;

  Set<String> get hashes => {for (final p in packs) p.sha256};

  GalleryEntry? byId(String id) => packs.where((p) => p.id == id).firstOrNull;
}

/// The kinds a reader lists. The gallery has `hosted` (the pack in its own
/// repo) and `linked` (an author's release, copied by the gallery): both
/// are served from the gallery's own copy, so both read alike. Any other
/// kind (`paid` is reserved) is skipped, never an error. An entry with no
/// `kind` is `hosted`: other sources follow the format without it.
const galleryKinds = {'hosted', 'linked'};

/// The highest `format` this build reads.
const galleryFormat = 1;

const galleryIndexMaxBytes = 512 * 1024, gallerySigMaxBytes = 1024, galleryMaxEntries = 200, galleryPreviewMaxBytes = 512 * 1024;

final _id = RegExp(r'^[a-z][a-z0-9-]{2,23}$');
final _sha = RegExp(r'^[0-9a-f]{64}$');
final _unsafe = RegExp(r'[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u2069\uFEFF]', unicode: true);

/// Reads [bytes] as an index; null when it is not one this build reads (too
/// big, not JSON, a newer `format`, no `issued`). One entry that cannot be
/// read is skipped on its own; a duplicate id keeps the highest version.
GalleryIndex? parseGalleryIndex(List<int> bytes) {
  if (bytes.length > galleryIndexMaxBytes) return null;
  final Object? j;
  try {
    j = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return null;
  }
  if (j is! Map) return null;
  final format = j['format'], issued = j['issued'], packs = j['packs'];
  if (format is! int || format < 1 || format > galleryFormat) return null;
  if (issued is! int || issued < 0 || packs is! List) return null;
  final name = _text(j['name'], 40) ?? '';
  final byId = <String, GalleryEntry>{};
  var skipped = 0;
  for (final e in packs.take(galleryMaxEntries)) {
    final entry = _entry(e);
    if (entry == null) {
      skipped++;
      continue;
    }
    final had = byId[entry.id];
    if (had == null || had.version < entry.version) byId[entry.id] = entry;
  }
  skipped += packs.length > galleryMaxEntries ? packs.length - galleryMaxEntries : 0;
  return GalleryIndex(format: format, name: name, issued: issued, packs: byId.values.toList(), skipped: skipped);
}

GalleryEntry? _entry(Object? e) {
  if (e is! Map) return null;
  final kind = e['kind'] ?? 'hosted';
  if (kind is! String || !galleryKinds.contains(kind)) return null;
  final id = e['id'], version = e['version'], sha = e['sha256'], bytes = e['bytes'], url = e['url'];
  if (id is! String || !_id.hasMatch(id)) return null;
  if (version is! int || version < 1) return null;
  if (sha is! String || !_sha.hasMatch(sha)) return null;
  if (bytes is! int || bytes < 1 || bytes > PackCore.maxBytes) return null;
  if (url is! String || !_address(url)) return null;
  final preview = e['preview'], previewSha = e['previewSha256'];
  final min = e['minOpenDash'] ?? 0;
  if (min is! int || min < 0) return null;
  final appearance = e['appearance'] ?? 'both';
  if (appearance is! String || !const {'dark', 'light', 'both'}.contains(appearance)) return null;
  final name = _text(e['name'], 24);
  if (name == null || name.isEmpty) return null;
  // A channel this reader does not know is never taken for stable.
  final channel = e['channel'] ?? 'stable';
  if (channel != 'stable' && channel != 'beta') return null;
  final pictures = e['pictures'];
  return GalleryEntry(
    id: id,
    version: version,
    name: name,
    blurb: _text(e['blurb'], 80) ?? '',
    author: _text(e['author'], 40) ?? '',
    appearance: appearance,
    sha256: sha,
    bytes: bytes,
    url: url,
    preview: preview is String && _address(preview) ? preview : null,
    previewSha256: previewSha is String && _sha.hasMatch(previewSha) ? previewSha : null,
    minOpenDash: min,
    kind: kind,
    beta: channel == 'beta',
    pictures: pictures is int && pictures > 0 && pictures <= PackCore.maxBackgrounds ? pictures : 0,
  );
}

/// A relative path under the index (no `..`, no scheme, no leading `/`), or
/// an https address.
bool _address(String s) {
  if (s.isEmpty || s.length > 300 || _unsafe.hasMatch(s) || s.contains('\\')) return false;
  if (s.startsWith('https://')) return Uri.tryParse(s)?.host.isNotEmpty ?? false;
  if (s.contains(':') || s.startsWith('/') || s.contains('?') || s.contains('#')) return false;
  return !s.split('/').any((p) => p.isEmpty || p == '.' || p == '..');
}

String? _text(Object? v, int max) {
  if (v is! String || _unsafe.hasMatch(v)) return null;
  final t = v.trim();
  return t.runes.length > max ? String.fromCharCodes(t.runes.take(max)) : t;
}

/// [path] (an entry's `url` or `preview`) as an address beside [indexUrl].
String galleryResolve(String indexUrl, String path) => path.startsWith('https://') ? path : Uri.parse(indexUrl).resolve(path).toString();
