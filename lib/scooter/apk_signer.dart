import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../adb/adb_api.g.dart';
import 'parse.dart';

// Reads who signed an app installed on the scooter without copying the APK
// (Brave's is over 200 MB): only the end-of-zip record and the APK Signing
// Block in front of the central directory come over, base64 through the
// shell. Apps signed with v1 (JAR) alone have no such block and go unchecked.

const _eocdMagic = 0x06054b50;
const _eocdMin = 22;
const _eocdSearch = _eocdMin + 0xffff;
const _blockMagic = 'APK Sig Block 42';
const _v2Id = 0x7109871a;
const _v3Id = 0xf05368c0;
const _v31Id = 0x1b93ad61;

/// Bigger than any signing block seen; a larger one is not read.
const _maxBlock = 4 << 20;

/// Offset of the central directory, from the zip's last [tail] bytes.
int? centralDirOffset(Uint8List tail) {
  final b = ByteData.sublistView(tail);
  for (var i = tail.length - _eocdMin; i >= 0; i--) {
    if (b.getUint32(i, Endian.little) != _eocdMagic) continue;
    final commentLen = b.getUint16(i + 20, Endian.little);
    if (i + _eocdMin + commentLen != tail.length) continue;
    return b.getUint32(i + 16, Endian.little);
  }
  return null;
}

/// The signing block's whole size, from the 24 bytes just before the central
/// directory: null when they don't end with its magic.
int? signingBlockSize(Uint8List footer) {
  if (footer.length != 24) return null;
  final magic = ascii.decode(footer.sublist(8), allowInvalid: true);
  if (magic != _blockMagic) return null;
  return ByteData.sublistView(footer).getUint64(0, Endian.little) + 8;
}

/// SHA-256 (hex) of each signer's certificate in a signing [block], from its
/// v3.1, v3 or v2 scheme, the newest present. Empty when it has none.
/// Whose certificate an APK Signing Block names, as the Android of [sdk]
/// reads it: the v3.1 block only from Android 13 (33), else v3, else v2,
/// and of a v3 block only the signers whose range holds that version.
///
/// Until 2026-12-21 the newest block was read whatever the scooter ran. An
/// app whose developer has moved to a new key (Google's) carries that key
/// in v3.1 and the first one in v3: on Android 10, which never reads v3.1,
/// it was shown as signed by someone else (the owner's Google Maps). And
/// an unread block is an unchecked one: a copy could have named anyone
/// there.
///
/// Without [sdk] (a file on this phone, before any scooter is asked):
/// every block's signers, for comparing with what a scooter has.
List<String> signerCerts(Uint8List block, {int? sdk}) {
  final b = ByteData.sublistView(block);
  final pairs = <int, Uint8List>{};
  var p = 8;
  final end = block.length - 24;
  while (p + 12 <= end) {
    final len = b.getUint64(p, Endian.little);
    if (len < 4 || p + 8 + len > end) break;
    pairs[b.getUint32(p + 8, Endian.little)] = Uint8List.sublistView(
      block,
      p + 12,
      p + 8 + len,
    );
    p += 8 + len;
  }
  List<String> of(int id, {required bool ranged}) {
    final scheme = pairs[id];
    if (scheme == null) return const [];
    final out = <String>[];
    for (final signer in _items(_prefixed(scheme, 0))) {
      final signedData = _prefixed(signer, 0);
      if (ranged && sdk != null) {
        final at = 4 + signedData.length;
        if (at + 8 > signer.length) throw const FormatException('truncated');
        final range = ByteData.sublistView(signer);
        if (sdk < range.getUint32(at, Endian.little) || sdk > range.getUint32(at + 4, Endian.little)) continue;
      }
      final digests = _prefixed(signedData, 0);
      final certs = _prefixed(signedData, 4 + digests.length);
      final first = _items(certs).firstOrNull;
      if (first != null) out.add(sha256.convert(first).toString());
    }
    return out;
  }

  if (sdk == null) {
    return {...of(_v31Id, ranged: true), ...of(_v3Id, ranged: true), ...of(_v2Id, ranged: false)}.toList();
  }
  if (sdk >= 33) {
    final v31 = of(_v31Id, ranged: true);
    if (v31.isNotEmpty) return v31;
  }
  final v3 = of(_v3Id, ranged: true);
  return v3.isNotEmpty ? v3 : of(_v2Id, ranged: false);
}

Uint8List _prefixed(Uint8List b, int at) {
  if (at + 4 > b.length) throw const FormatException('truncated');
  final len = ByteData.sublistView(b).getUint32(at, Endian.little);
  if (at + 4 + len > b.length) throw const FormatException('truncated');
  return Uint8List.sublistView(b, at + 4, at + 4 + len);
}

/// A sequence of length-prefixed items.
Iterable<Uint8List> _items(Uint8List seq) sync* {
  var p = 0;
  while (p < seq.length) {
    final item = _prefixed(seq, p);
    yield item;
    p += 4 + item.length;
  }
}

/// Certificate digests of [pkg] as installed, or null when they couldn't be
/// read: no shell tools for it, a v1-only app, an unexpected file. [apk]:
/// its path, when Android has just said it.
Future<List<String>?> installedSigners(
  Future<ShellReply> Function(String) sh,
  String pkg, {
  int? sdk,
  String? apk,
}) async {
  try {
    sdk ??= await androidSdk(sh);
    if (sdk == null) return null;
    final path = apk ?? parsePmPath((await sh('pm path $pkg')).output);
    if (path == null) return null;
    final q = "'${path.replaceAll("'", "'\\''")}'";
    Future<Uint8List?> read(String cmd) async {
      final r = await sh('$cmd | base64');
      if (r.exitCode != 0) return null;
      return base64.decode(r.output.replaceAll(RegExp(r'\s'), ''));
    }

    final tail = await read('tail -c $_eocdSearch $q');
    if (tail == null) return null;
    final cd = centralDirOffset(tail);
    if (cd == null || cd < 32) return null;
    final footer = await read('tail -c +${cd - 24 + 1} $q | head -c 24');
    final size = footer == null ? null : signingBlockSize(footer);
    if (size == null || size > _maxBlock || size > cd) return null;
    final block = await read('tail -c +${cd - size + 1} $q | head -c $size');
    if (block == null || block.length != size) return null;
    final certs = signerCerts(block, sdk: sdk);
    return certs.isEmpty ? null : certs;
  } on FormatException {
    return null;
  }
}

/// The scooter's Android version (`ro.build.version.sdk`), or null when it
/// does not say.
Future<int?> androidSdk(Future<ShellReply> Function(String) sh) async =>
    int.tryParse((await sh('getprop ro.build.version.sdk')).output.trim());

/// Certificate digests of the APK file at [path] on this phone, read the
/// same way from its signing block; null when it has none (v1 only) or the
/// file is not what it should be.
List<String>? fileSigners(String path) {
  RandomAccessFile? f;
  try {
    f = File(path).openSync();
    final len = f.lengthSync();
    final tailLen = min(len, _eocdSearch);
    f.setPositionSync(len - tailLen);
    final cd = centralDirOffset(f.readSync(tailLen));
    if (cd == null || cd < 32 || cd > len) return null;
    f.setPositionSync(cd - 24);
    final size = signingBlockSize(f.readSync(24));
    if (size == null || size > _maxBlock || size > cd) return null;
    f.setPositionSync(cd - size);
    final block = f.readSync(size);
    if (block.length != size) return null;
    final certs = signerCerts(block);
    return certs.isEmpty ? null : certs;
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  } finally {
    f?.closeSync();
  }
}
