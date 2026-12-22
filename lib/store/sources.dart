import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../releases/release.dart' show kMirrorBase, kUserAgent;
import '../scooter/catalog_format.dart' show verifyCatalog;
import '../theme_pack/core_data.dart';
import '../theme_pack/gallery_index.dart' show galleryKinds;
import 'pack_handoff.dart';
import 'picture.dart';

const kIndexMaxBytes = 512 * 1024, kSigMaxBytes = 1024, kPreviewMaxBytes = 512 * 1024;
const kIndexMaxPacks = 200;
const kSourceUrlMax = 2048;

/// The official gallery, built in by the build that publishes it; empty
/// until the gallery is published, and then the Sources screen leaves it out.
const kGalleryUrl = String.fromEnvironment('GALLERY_URL', defaultValue: 'https://abhijithvijayan.github.io/opendash-themes/themes/v1/index.json');
const kGalleryKey = String.fromEnvironment('GALLERY_KEY', defaultValue: 'T9OCKOx82z9bl87vwpSic6yQPlp8OdBWdaZzHdX2ZUU=');

/// The warning a source that is neither the gallery nor recommended gets
/// once, when the first such source is added.
const kSourceTrustWarning = 'OpenDash checks that a theme is readable and safe to ride with. '
    'It cannot check what its pictures show. Add only sources you trust.';

final _packId = RegExp(r'^[a-z][a-z0-9-]{2,23}$');
final _shaHex = RegExp(r'^[0-9a-f]{64}$');

/// [key] as standard base64 of its 32 raw bytes, from standard or URL-safe
/// base64 with or without padding; null when it is not an Ed25519 public key.
/// A space inside it is a `+` that a link's query or fragment decoded.
String? normalizeKey(String key) {
  var k = key.trim().replaceAll(' ', '+').replaceAll('-', '+').replaceAll('_', '/');
  if (k.isEmpty || k.length > 64) return null;
  k = k.padRight((k.length + 3) ~/ 4 * 4, '=');
  try {
    final bytes = base64.decode(k);
    return bytes.length == 32 ? base64.encode(bytes) : null;
  } on FormatException {
    return null;
  }
}

/// Where OpenDash keeps a source's packs: the first 16 hex of the SHA-256 of
/// its public key's bytes. [key] is normalized ([normalizeKey]).
String spaceOf(String key) => sha256Hex(base64.decode(key)).substring(0, 16);

/// An https address with a host and no user or password in it.
bool sourceAddress(String url) {
  if (url.length > kSourceUrlMax || url.contains(RegExp(r'\s'))) return false;
  final u = Uri.tryParse(url);
  return u != null && u.scheme == 'https' && u.host.isNotEmpty && u.userInfo.isEmpty;
}

/// [url] written as one source is: scheme and host in lower case, no
/// default port, no fragment, no `.` or `..` segments, and a folder (no
/// path, a trailing `/`, or a last segment without a `.`) naming its
/// `index.json`, where every source keeps it. Null when it is not a source
/// address ([sourceAddress]).
String? normalizeSourceUrl(String url) {
  final t = url.trim();
  if (!sourceAddress(t)) return null;
  final u = Uri.parse(t).normalizePath();
  var path = u.path;
  if (path.isEmpty || path.endsWith('/')) {
    path = '${path.isEmpty ? '/' : path}index.json';
  } else if (!path.substring(path.lastIndexOf('/') + 1).contains('.')) {
    path = '$path/index.json';
  }
  final out = Uri(scheme: 'https', host: u.host, port: u.hasPort ? u.port : null, path: path, query: u.query.isEmpty ? null : u.query).toString();
  return sourceAddress(out) ? out : null;
}

/// Whether [a] and [b] are one source's address, however each is written.
bool sameSourceUrl(String a, String b) => (normalizeSourceUrl(a) ?? a) == (normalizeSourceUrl(b) ?? b);

typedef SourceLink = ({String url, String key, String? name});

/// A source as a rider is given it, in one of three forms:
/// `opendash-source:?url=<index address>&key=<base64 key>&name=<name>`,
/// the index's https address with `#key=<base64 key>&name=<name>` after it
/// (the part after # never reaches the server), or the address and the key
/// pasted apart ([key]). Null when there is no https address and key.
SourceLink? parseSourceLink(String text, {String? key}) {
  final t = text.trim();
  final u = Uri.tryParse(t);
  if (u == null) return null;
  String? url, k = key, name;
  if (u.scheme == 'opendash-source') {
    final q = u.queryParameters;
    url = q['url'];
    k ??= q['key'];
    name = q['name'];
  } else if (u.scheme == 'https') {
    final f = u.hasFragment ? Uri.splitQueryString(u.fragment) : const <String, String>{};
    url = u.removeFragment().toString();
    k ??= f['key'];
    name = f['name'];
  }
  final nk = k == null ? null : normalizeKey(k);
  final nu = url == null ? null : normalizeSourceUrl(url);
  if (nu == null || nk == null) return null;
  final n = name == null ? null : cleanSourceName(name);
  return (url: nu, key: nk, name: n == null || n.isEmpty ? null : n);
}

/// [s] as a link to pass on ([parseSourceLink] reads it back).
String sourceLinkOf({required String url, required String key, String? name}) =>
    Uri(scheme: 'opendash-source', queryParameters: {'url': url, 'key': key, 'name': ?name}).toString();

/// One pack a source offers. [url] and [preview] are absolute https.
class IndexPack {
  const IndexPack({
    required this.id,
    required this.version,
    required this.name,
    required this.blurb,
    required this.sha256,
    required this.bytes,
    required this.url,
    this.preview,
    this.minOpenDash,
    this.beta = false,
  });
  final String id, name, blurb, sha256, url;
  final int version, bytes;
  final String? preview;
  final int? minOpenDash;

  /// For riders on OpenDash's beta channel.
  final bool beta;
}

class SourceIndex {
  const SourceIndex(this.name, this.issued, this.packs);
  final String name;
  final int issued;
  final List<IndexPack> packs;
}

String? _text(Object? v, int max) {
  if (v is! String) return null;
  return cleanText(v.length > max * 4 ? v.substring(0, max * 4) : v, max);
}

String? _https(Object? v, Uri base) {
  if (v is! String || v.isEmpty || v.length > kSourceUrlMax) return null;
  try {
    final r = base.resolve(v).toString();
    return sourceAddress(r) ? r : null;
  } on FormatException {
    return null;
  }
}

/// `index.json` read from [base]: `{"format":1,"name","issued","packs":[{id,
/// version, name, blurb, sha256, bytes, url, preview, minOpenDash, kind}]}`. An
/// entry that does not read is left out on its own; of two with one id, the
/// higher version stays. Null for a file that is not an index, or one of a
/// newer format.
SourceIndex? parseIndex(String json, Uri base) {
  final Object? j;
  try {
    j = jsonDecode(json);
  } on FormatException {
    return null;
  }
  if (j is! Map || j['format'] != 1 || j['issued'] is! int || (j['issued'] as int) < 0 || j['packs'] is! List) return null;
  final byId = <String, IndexPack>{};
  for (final e in (j['packs'] as List).take(kIndexMaxPacks)) {
    if (e is! Map) continue;
    // `hosted` and `linked` read alike (the gallery serves its own copy of
    // both); any other kind (`paid` is reserved) is skipped, never an error.
    final kind = e['kind'] ?? 'hosted';
    if (kind is! String || !galleryKinds.contains(kind)) continue;
    final id = e['id'], version = e['version'], sha = e['sha256'], bytes = e['bytes'], min = e['minOpenDash'];
    final name = _text(e['name'], 24), url = _https(e['url'], base);
    if (id is! String || !_packId.hasMatch(id) || version is! int || version < 1) continue;
    if (sha is! String || !_shaHex.hasMatch(sha) || bytes is! int || bytes < 1 || bytes > PackCore.maxBytes) continue;
    if (name == null || name.isEmpty || url == null || (min != null && min is! int)) continue;
    // A channel this app does not know is never taken for stable.
    final channel = e['channel'] ?? 'stable';
    if (channel != 'stable' && channel != 'beta') continue;
    final p = IndexPack(
      id: id,
      version: version,
      name: name,
      blurb: _text(e['blurb'], 80) ?? '',
      sha256: sha,
      bytes: bytes,
      url: url,
      preview: _https(e['preview'], base),
      minOpenDash: min as int?,
      beta: channel == 'beta',
    );
    if ((byId[id]?.version ?? 0) < version) byId[id] = p;
  }
  return SourceIndex(_text(j['name'], 24) ?? '', j['issued'] as int, byId.values.toList());
}

/// The same file on the project's mirror (`server/mirror` in OpenDash), for
/// a file of the official gallery; null for any other address. The gallery
/// had one host, GitHub Pages: gone with the repository (read 2026-12-22).
/// What comes from there is checked as ever, by the index's signature and
/// each file's SHA-256.
String? galleryMirror(String url) {
  if (kGalleryUrl.isEmpty || !kMirrorBase.endsWith('/gh')) return null;
  final dir = kGalleryUrl.substring(0, kGalleryUrl.lastIndexOf('/') + 1);
  if (!url.startsWith(dir)) return null;
  return '${kMirrorBase.substring(0, kMirrorBase.length - 3)}/themes/v1/${url.substring(dir.length)}';
}

/// At most [max] bytes of [url], or of its place on the mirror when it has
/// one and [url] gives nothing; null for anything else, a failure or more.
Future<Uint8List?> getCapped(http.Client client, String url, int max, {Duration timeout = const Duration(seconds: 30)}) async {
  final got = await _getOnce(client, url, max, timeout);
  final mirror = got == null ? galleryMirror(url) : null;
  return mirror == null ? got : _getOnce(client, mirror, max, timeout);
}

Future<Uint8List?> _getOnce(http.Client client, String url, int max, Duration timeout) async {
  try {
    final res = await client.send(http.Request('GET', Uri.parse(url))..headers['User-Agent'] = kUserAgent).timeout(timeout);
    if (res.statusCode != 200 || (res.contentLength ?? 0) > max) return null;
    final out = BytesBuilder(copy: false);
    await for (final chunk in res.stream.timeout(timeout)) {
      out.add(chunk);
      if (out.length > max) return null;
    }
    return out.takeBytes();
  } catch (_) {
    return null;
  }
}

sealed class IndexFetch {
  const IndexFetch();
}

class IndexFetched extends IndexFetch {
  const IndexFetched(this.index, this.json, this.sig);
  final SourceIndex index;
  final String json, sig;
}

class IndexRefused extends IndexFetch {
  const IndexRefused(this.why);
  final String why;
}

/// The source at [url] signed by [key], no older than [issuedFloor].
Future<IndexFetch> fetchIndex(http.Client client, {required String url, required String key, int issuedFloor = 0}) async {
  final body = await getCapped(client, url, kIndexMaxBytes);
  final sig = await getCapped(client, '$url.sig', kSigMaxBytes);
  if (body == null || sig == null) return const IndexRefused("The source didn't answer. Try again later.");
  final String json, sigText;
  try {
    json = utf8.decode(body);
    sigText = utf8.decode(sig);
  } on FormatException {
    return const IndexRefused("The source's list could not be read.");
  }
  if (!await verifyCatalog(body, sigText, key)) {
    return const IndexRefused("The source's list is not signed with its key. It may have been changed by someone else.");
  }
  final index = parseIndex(json, Uri.parse(url));
  if (index == null) return const IndexRefused("The source's list could not be read. This app may need an update.");
  if (index.issued < issuedFloor) return const IndexRefused("The source sent an older list than the one seen before, so it was not taken.");
  return IndexFetched(index, json, sigText);
}

/// [p]'s file, whole and as the index says it is; null otherwise.
Future<Uint8List?> fetchPack(http.Client client, IndexPack p) async {
  final bytes = await getCapped(client, p.url, p.bytes);
  if (bytes == null || bytes.length != p.bytes || sha256Hex(bytes) != p.sha256) return null;
  return bytes;
}

/// [p]'s preview picture, when it is one and not too big.
Future<Uint8List?> fetchPreview(http.Client client, IndexPack p) async {
  final url = p.preview;
  if (url == null) return null;
  final bytes = await getCapped(client, url, kPreviewMaxBytes);
  return bytes != null && knownPicture(bytes) ? bytes : null;
}
