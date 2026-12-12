import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../releases/release.dart' show kUserAgent;
import 'picture.dart';

/// The largest picture a rider can bring in, from anywhere.
const kPickedPictureMax = 30 * 1024 * 1024;

/// A zip is read whole, so it is held to this.
const kZipMaxBytes = 100 * 1024 * 1024;

/// What a zip or a folder may hold before it is not read: files, the
/// pictures listed to choose from, and their bytes together.
const kImportMaxEntries = 2000,
    kImportMaxPictures = 40,
    kImportMaxTotal = 160 * 1024 * 1024;

typedef FoundPicture = ({String name, Uint8List bytes});

/// The pictures found in a zip or a folder, and why some or all were not.
typedef PictureListing = ({List<FoundPicture> pictures, String? note});

final _pictureName = RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false);

/// [path]'s last part, or null for one that climbs out of its folder,
/// starts at a root, or is hidden: nothing here is written anywhere, but a
/// name like that is no picture a rider meant.
String? _safeName(String path) {
  final parts = path.split(RegExp(r'[/\\]'));
  if (path.startsWith('/') ||
      path.startsWith(r'\') ||
      path.contains(':') ||
      parts.any((p) => p == '..' || p == '__MACOSX')) {
    return null;
  }
  final name = parts.last;
  if (name.isEmpty || name.startsWith('.') || !_pictureName.hasMatch(name)) {
    return null;
  }
  return name;
}

/// How many files [zip] says it holds, from its end record, before anything
/// else is read; null when it has none, or a zip64 one.
int? _zipEntries(Uint8List zip) {
  final from = zip.length - 22;
  final to = from - 0xFFFF < 0 ? 0 : from - 0xFFFF;
  for (var i = from; i >= to; i--) {
    if (zip[i] == 0x50 && zip[i + 1] == 0x4B && zip[i + 2] == 0x05 && zip[i + 3] == 0x06) {
      final n = zip[i + 10] | zip[i + 11] << 8;
      return n == 0xFFFF ? null : n;
    }
  }
  return null;
}

/// The pictures in [zip], read in memory and never written out. Holds to
/// [kImportMaxEntries], [kImportMaxPictures], [kPickedPictureMax] each and
/// [kImportMaxTotal] together, by the sizes the zip gives, which its reader
/// never decodes past. Links, folders and odd paths are passed over. Runs
/// in a worker isolate.
PictureListing picturesInZip(Uint8List zip) {
  if (zip.length < 22) return (pictures: const [], note: 'That file is not a zip.');
  final count = _zipEntries(zip);
  if (count == null) return (pictures: const [], note: 'That file is not a zip this app can read.');
  if (count > kImportMaxEntries) {
    return (pictures: const [], note: 'That zip holds more than $kImportMaxEntries files. Unzip it and pick a folder of pictures instead.');
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(zip);
  } catch (_) {
    return (pictures: const [], note: 'That zip could not be read.');
  }
  final out = <FoundPicture>[];
  var total = 0;
  String? note;
  for (final f in archive.files) {
    if (!f.isFile || f.isSymbolicLink || (f.mode & 0xF000) == 0xA000) continue;
    final name = _safeName(f.name);
    if (name == null) continue;
    if (f.size <= 0 || f.size > kPickedPictureMax) {
      note ??= 'Some pictures are over ${kPickedPictureMax >> 20} MB and were left out.';
      continue;
    }
    if (out.length == kImportMaxPictures || total + f.size > kImportMaxTotal) {
      note = 'Only the first ${out.length} pictures are shown.';
      break;
    }
    try {
      final bytes = f.readBytes();
      if (bytes == null || bytes.length > kPickedPictureMax || !knownPicture(bytes)) continue;
      total += bytes.length;
      out.add((name: name, bytes: bytes));
    } catch (_) {
      continue;
    }
  }
  if (out.isEmpty) note ??= 'There are no JPEG, PNG or WebP pictures in that zip.';
  return (pictures: out, note: note);
}

/// The pictures in the folder at [path] and the folders in it, read the
/// same way as a zip's. Links are not followed.
Future<PictureListing> picturesInFolder(String path) async {
  final out = <FoundPicture>[];
  var total = 0, seen = 0;
  String? note;
  try {
    await for (final e in Directory(path).list(recursive: true, followLinks: false)) {
      if (++seen > kImportMaxEntries) {
        note = 'That folder holds more than $kImportMaxEntries files; only the first were looked at.';
        break;
      }
      if (e is! File) continue;
      final rel = e.path.startsWith(path) ? e.path.substring(path.length) : e.path;
      final name = _safeName(rel.replaceFirst(RegExp(r'^[/\\]+'), ''));
      if (name == null) continue;
      final size = await e.length();
      if (size <= 0 || size > kPickedPictureMax) {
        note ??= 'Some pictures are over ${kPickedPictureMax >> 20} MB and were left out.';
        continue;
      }
      if (out.length == kImportMaxPictures || total + size > kImportMaxTotal) {
        note = 'Only the first ${out.length} pictures are shown.';
        break;
      }
      final bytes = await e.readAsBytes();
      if (bytes.length > kPickedPictureMax || !knownPicture(bytes)) continue;
      total += bytes.length;
      out.add((name: name, bytes: bytes));
    }
  } on FileSystemException {
    return (
      pictures: out,
      note: out.isEmpty
          ? 'This phone did not let the app read that folder. Use Choose photos and select the pictures in it instead.'
          : note,
    );
  }
  if (out.isEmpty) note ??= 'There are no JPEG, PNG or WebP pictures in that folder.';
  return (pictures: out, note: note);
}

/// One picture from [link], as a browser downloads it: https only, every
/// redirect too, at most [kPickedPictureMax], a picture by its type and by
/// its first bytes, given up after [timeout].
Future<({FoundPicture? picture, String? error})> fetchPictureFromLink(
  http.Client client,
  String link, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  ({FoundPicture? picture, String? error}) fail(String why) => (picture: null, error: why);
  var uri = Uri.tryParse(link.trim());
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
    return fail('Paste a link to a picture that starts with https://');
  }
  try {
    final deadline = DateTime.now().add(timeout);
    Duration left() {
      final d = deadline.difference(DateTime.now());
      if (d <= Duration.zero) throw TimeoutException('link');
      return d;
    }

    for (var hop = 0;; hop++) {
      final req = http.Request('GET', uri!)
        ..followRedirects = false
        ..headers['User-Agent'] = kUserAgent
        ..headers['Accept'] = 'image/jpeg, image/png, image/webp';
      final res = await client.send(req).timeout(left());
      if (res.isRedirect || (res.statusCode >= 300 && res.statusCode < 400)) {
        final to = res.headers['location'];
        await res.stream.drain<void>().timeout(left()).catchError((_) {});
        if (to == null || hop == 5) return fail('That link sends the download elsewhere too many times.');
        final next = uri.resolve(to);
        if (next.scheme != 'https') return fail('That link sends the download to an address that is not secure (https).');
        uri = next;
        continue;
      }
      if (res.statusCode != 200) {
        await res.stream.drain<void>().timeout(left()).catchError((_) {});
        return fail('The site answered with an error (${res.statusCode}). Check the link.');
      }
      final type = (res.headers['content-type'] ?? '').split(';').first.trim().toLowerCase();
      if (!const {'image/jpeg', 'image/jpg', 'image/png', 'image/webp'}.contains(type)) {
        unawaited(res.stream.drain<void>().catchError((_) {}));
        return fail('That link opens a page, not a picture. Open the picture on its own, then copy its address.');
      }
      if ((res.contentLength ?? 0) > kPickedPictureMax) {
        unawaited(res.stream.drain<void>().catchError((_) {}));
        return fail('That picture is over ${kPickedPictureMax >> 20} MB.');
      }
      final out = BytesBuilder(copy: false);
      await for (final chunk in res.stream.timeout(left())) {
        out.add(chunk);
        if (out.length > kPickedPictureMax) return fail('That picture is over ${kPickedPictureMax >> 20} MB.');
      }
      final bytes = out.takeBytes();
      if (!knownPicture(bytes)) return fail('That link did not give a JPEG, PNG or WebP picture.');
      final segments = uri.pathSegments.where((s) => s.isNotEmpty);
      return (picture: (name: segments.isEmpty ? uri.host : segments.last, bytes: bytes), error: null);
    }
  } on TimeoutException {
    return fail('The site took too long to answer. Try again, or another link.');
  } catch (_) {
    return fail("The picture couldn't be downloaded. Check the link and the phone's connection.");
  }
}
