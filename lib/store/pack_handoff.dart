import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../adb/adb.dart';
import '../scooter/ids.dart';
import '../scooter/inbox_handoff.dart';
import '../scooter/operations.dart';
import '../theme_pack/core_data.dart';

/// The limits OpenDash reads the inbox with (its `lib/state/pack_inbox.dart`).
const kPictureMaxBytes = 8 * 1024 * 1024;
const kSourceNameMax = 24;

/// What OpenDash reads of a gallery index handed over (its `gallery_index.dart`).
const kGalleryIndexMaxBytes = 512 * 1024, kGallerySigMaxBytes = 1024;

final _space = RegExp(r'^(local|[0-9a-f]{16})$');
final _sha = RegExp(r'^[0-9a-f]{64}$');
final _unsafe = RegExp(
  r'[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u2069\uFEFF]',
  unicode: true,
);

String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// A source's name as OpenDash takes it: no hidden characters, at most 24.
String cleanSourceName(String name) => cleanText(name, kSourceNameMax);

/// [text] without hidden characters, trimmed, at most [max] characters.
String cleanText(String text, int max) =>
    String.fromCharCodes(text.replaceAll(_unsafe, '').trim().runes.take(max));

/// One `.odtheme` to send, and where OpenDash is to keep it: `local` for the
/// rider's own, else the first 16 hex of the SHA-256 of its source's key.
class PackFile {
  PackFile(this.bytes, {required this.space, required String sourceName})
    : sourceName = cleanSourceName(sourceName),
      sha = sha256Hex(bytes);
  final Uint8List bytes;
  final String space, sourceName, sha;

  Map<String, Object?> get entry => {
    'sha256': sha,
    'space': space,
    'sourceName': sourceName,
  };
}

/// Leaves [packs] in OpenDash's inbox, each file first, then
/// `theme-pack-pending.json`, and asks OpenDash to look. [tryIt]: the one it
/// starts a trial of once installed. A pending file OpenDash has not read
/// yet keeps its packs behind these, up to its limit. OpenDash checks each
/// again and is the only judge. [galleryIndex]: the gallery's verified
/// index and its signature, sent with a gallery pack (`theme-packs/
/// index.json` and `index.json.sig`): OpenDash verifies them with its own
/// key, and only then takes the pack as the gallery's.
Future<String> packHandoff(
  Adb adb,
  List<PackFile> packs, {
  String? tryIt,
  ({String json, String sig})? galleryIndex,
}) async {
  if (packs.isEmpty || packs.length > PackCore.maxPacks) {
    throw ArgumentError('1 to ${PackCore.maxPacks} packs');
  }
  for (final p in packs) {
    if (!_space.hasMatch(p.space)) throw ArgumentError('space ${p.space}');
    if (p.bytes.length > PackCore.maxBytes) {
      throw ArgumentError('a pack is at most ${PackCore.maxBytes} bytes');
    }
  }
  if (tryIt != null && !packs.any((p) => p.sha == tryIt)) {
    throw ArgumentError('try is not one of the packs');
  }
  if (galleryIndex != null &&
      (utf8.encode(galleryIndex.json).length > kGalleryIndexMaxBytes ||
          utf8.encode(galleryIndex.sig).length > kGallerySigMaxBytes)) {
    throw ArgumentError('the gallery index is too big');
  }
  final request = newThemeRequestId();

  const dir = 'theme-packs';
  await _mkdir(adb, dir);
  for (final p in packs) {
    await stageInboxBytes(adb, '$dir/${p.sha}.odtheme', p.bytes);
  }
  if (galleryIndex != null) {
    await stageInboxBytes(
      adb,
      '$dir/index.json',
      Uint8List.fromList(utf8.encode(galleryIndex.json)),
    );
    await stageInboxBytes(
      adb,
      '$dir/index.json.sig',
      Uint8List.fromList(utf8.encode(galleryIndex.sig)),
    );
  }
  final unread = await _unreadPending(adb);
  final shas = {for (final p in packs) p.sha};
  final entries = [
    for (final p in packs) p.entry,
    ...?unread?.packs.where((e) => !shas.contains(e['sha256'])),
  ].take(PackCore.maxPacks).toList();
  final kept = tryIt ?? unread?.tryIt;
  await stageInboxFile(
    adb,
    'theme-pack-pending.json',
    jsonEncode({
      'v': 1,
      'request': request,
      'packs': entries,
      'try': entries.any((e) => e['sha256'] == kept) ? kept : null,
    }),
  );
  await askOpenDashToLook(adb);
  return request;
}

/// The rider's own picture under built-in [theme] (`classic` or `apex`):
/// [dash], [lock] or both, as JPEG, PNG or WebP; [extra] scrim on top of what
/// OpenDash's check finds; shown under [side]'s palettes only.
Future<String> ownPictureHandoff(
  Adb adb, {
  required String theme,
  Uint8List? dash,
  Uint8List? lock,
  List<String> remove = const [],
  double extra = 0,
  String side = 'both',
}) async {
  if (theme != 'classic' && theme != 'apex') {
    throw ArgumentError('only Classic and Apex take a picture');
  }
  if (dash == null && lock == null && remove.isEmpty) {
    throw ArgumentError('no picture or removal');
  }
  if (remove.toSet().length != remove.length ||
      remove.any((p) => !const {'dash', 'lock'}.contains(p))) {
    throw ArgumentError('remove must name dash and/or lock');
  }
  if (!extra.isFinite || extra < 0 || extra > 0.4) {
    throw ArgumentError('extra is 0 to 0.4');
  }
  if (!const {'dark', 'light', 'both'}.contains(side)) {
    throw ArgumentError('side $side');
  }
  for (final b in [?dash, ?lock]) {
    if (b.length > kPictureMaxBytes) {
      throw ArgumentError('a picture is at most 8 MB');
    }
  }

  final request = newThemeRequestId();
  const dir = 'own-picture';
  await _mkdir(adb, dir);
  for (final b in {?dash, ?lock}) {
    await stageInboxBytes(adb, '$dir/${sha256Hex(b)}.img', b);
  }
  await stageInboxFile(
    adb,
    'own-picture-pending.json',
    jsonEncode({
      'v': 1,
      'request': request,
      'theme': theme,
      'dash': dash == null ? null : sha256Hex(dash),
      'lock': lock == null ? null : sha256Hex(lock),
      'remove': remove,
      'extra': extra,
      'side': side,
    }),
  );
  await askOpenDashToLook(adb);
  return request;
}

Future<void> _mkdir(Adb adb, String dir) async {
  if ((await adb.shell('mkdir -p $kOpenDashInbox/$dir')).exitCode != 0) {
    throw StateError('the scooter refused the folder');
  }
}

/// The pending packs OpenDash has not taken yet, when they read.
Future<({List<Map<String, Object?>> packs, String? tryIt})?> _unreadPending(
  Adb adb,
) async {
  final dir = await Directory.systemTemp.createTemp('opendash-pending-');
  try {
    final local = File('${dir.path}/pending.json');
    await adb.pull('$kOpenDashInbox/theme-pack-pending.json', local.path);
    final j = jsonDecode(await local.readAsString());
    if (j is! Map || j['v'] != 1 || j['packs'] is! List) return null;
    final packs = <Map<String, Object?>>[];
    for (final p in j['packs'] as List) {
      if (p is! Map) return null;
      final sha = p['sha256'], space = p['space'], name = p['sourceName'];
      if (sha is! String ||
          !_sha.hasMatch(sha) ||
          space is! String ||
          !_space.hasMatch(space) ||
          name is! String) {
        return null;
      }
      packs.add({
        'sha256': sha,
        'space': space,
        'sourceName': cleanSourceName(name),
      });
    }
    final t = j['try'];
    return (packs: packs, tryIt: t is String ? t : null);
  } catch (_) {
    return null;
  } finally {
    await dir.delete(recursive: true).catchError((_) => dir);
  }
}
