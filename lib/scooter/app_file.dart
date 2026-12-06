import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';

import 'apk_signer.dart';

// An app file the rider picked on their phone: one APK, or a bundle of the
// pieces of a split app (.apks, .apkm, .xapk), which are all zips of APKs.
// What each piece says it is comes from its own manifest and signing block,
// read here; the base is read again by Android before anything is decided.

/// The root `<manifest>` of a binary AndroidManifest.xml: the package, and
/// the split's name for a piece that is not the base.
typedef ManifestHead = ({String package, String? split});

const _xmlType = 0x0003, _stringPool = 0x0001, _startElement = 0x0102;
const _utf8Flag = 0x100, _typeString = 0x03, _noIndex = 0xffffffff;

/// [ManifestHead] of a compiled AndroidManifest.xml, null when it is not one.
ManifestHead? readManifestHead(Uint8List b) {
  try {
    final d = ByteData.sublistView(b);
    if (b.length < 8 || d.getUint16(0, Endian.little) != _xmlType) return null;
    String? Function(int)? str;
    var p = d.getUint16(2, Endian.little);
    while (p + 8 <= b.length) {
      final type = d.getUint16(p, Endian.little);
      final size = d.getUint32(p + 4, Endian.little);
      if (size < 8 || p + size > b.length) return null;
      if (type == _stringPool) {
        str = _strings(b, p);
      } else if (type == _startElement) {
        // The first element is the root: anything but <manifest> is no manifest.
        if (str == null || str(d.getUint32(p + 20, Endian.little)) != 'manifest') return null;
        final ext = p + 16;
        final start = d.getUint16(ext + 8, Endian.little);
        final each = d.getUint16(ext + 10, Endian.little);
        final count = d.getUint16(ext + 12, Endian.little);
        String? package, split;
        for (var i = 0; i < count; i++) {
          final a = ext + start + i * each;
          final name = str(d.getUint32(a + 4, Endian.little));
          final raw = d.getUint32(a + 8, Endian.little);
          final value = raw != _noIndex
              ? str(raw)
              : d.getUint8(a + 15) == _typeString
              ? str(d.getUint32(a + 16, Endian.little))
              : null;
          if (name == 'package') package = value;
          if (name == 'split') split = value;
        }
        if (package == null || package.isEmpty) return null;
        return (package: package, split: split == null || split.isEmpty ? null : split);
      }
      p += size;
    }
    return null;
  } on RangeError {
    return null;
  }
}

/// The string pool chunk at [p], read one string at a time as asked for.
String? Function(int) _strings(Uint8List b, int p) {
  final d = ByteData.sublistView(b);
  final count = d.getUint32(p + 8, Endian.little);
  final utf8Pool = d.getUint32(p + 16, Endian.little) & _utf8Flag != 0;
  final data = p + d.getUint32(p + 20, Endian.little);
  final offsets = p + d.getUint16(p + 2, Endian.little);
  return (i) {
    if (i < 0 || i >= count) return null;
    var o = data + d.getUint32(offsets + i * 4, Endian.little);
    if (utf8Pool) {
      // Its length in UTF-16 units, then in bytes: each one byte, or two
      // when the first has its top bit set.
      o += b[o] & 0x80 != 0 ? 2 : 1;
      var n = b[o];
      if (n & 0x80 != 0) {
        n = (n & 0x7f) << 8 | b[o + 1];
        o += 2;
      } else {
        o += 1;
      }
      return utf8.decode(Uint8List.sublistView(b, o, o + n), allowMalformed: true);
    }
    var n = d.getUint16(o, Endian.little);
    o += 2;
    if (n & 0x8000 != 0) {
      n = (n & 0x7fff) << 16 | d.getUint16(o, Endian.little);
      o += 2;
    }
    return String.fromCharCodes([for (var k = 0; k < n; k++) d.getUint16(o + k * 2, Endian.little)]);
  };
}

/// One APK of the app, as it says of itself.
class ApkPiece {
  const ApkPiece({required this.path, required this.package, this.split, this.signers});

  /// On this phone: the picked file, or a copy taken out of a bundle.
  final String path;
  final String package;

  /// The split's name (`config.arm64_v8a`); null for the base.
  final String? split;

  /// Its certificates' SHA-256, from its signing block; null when unread.
  final List<String>? signers;

  bool get isBase => split == null;
}

enum AppFileProblem {
  /// Not an APK, nor a zip with APKs in it.
  notAnApp,

  /// A zip that can't be read: damaged, or locked to one installer.
  unreadable,
}

class AppFileError implements Exception {
  const AppFileError(this.problem);
  final AppFileProblem problem;
  @override
  String toString() => 'AppFileError(${problem.name})';
}

class AppFile {
  const AppFile(this.pieces, {this.hadObb = false});
  final List<ApkPiece> pieces;

  /// A bundle that also carried game data (OBB), which is not installed.
  final bool hadObb;
}

/// The pieces of the app in the file at [path]. A bundle's APKs are copied
/// into [work], under neutral names. Throws [AppFileError].
Future<AppFile> openAppFile(String path, Directory work) async {
  final input = InputFileStream(path);
  try {
    final Archive zip;
    try {
      zip = ZipDecoder().decodeStream(input);
    } catch (_) {
      throw const AppFileError(AppFileProblem.notAnApp);
    }
    final manifest = zip.findFile('AndroidManifest.xml');
    if (manifest != null) {
      final head = _head(manifest);
      if (head == null) throw const AppFileError(AppFileProblem.notAnApp);
      return AppFile([ApkPiece(path: path, package: head.package, split: head.split, signers: fileSigners(path))]);
    }
    final names = [for (final f in zip.files) if (f.isFile) f.name];
    // bundletool's .apks keeps whole-app builds for old Android beside the
    // splits; with splits there, those are not pieces.
    final hasSplits = names.any((n) => n.startsWith('splits/'));
    final apks = [
      for (final f in zip.files)
        if (f.isFile && f.name.toLowerCase().endsWith('.apk') && !(hasSplits && f.name.startsWith('standalones/'))) f,
    ];
    final hadObb = names.any((n) => n.toLowerCase().endsWith('.obb'));
    if (apks.isEmpty) throw const AppFileError(AppFileProblem.notAnApp);
    await work.create(recursive: true);
    final pieces = <ApkPiece>[];
    for (final (i, f) in apks.indexed) {
      final out = '${work.path}/$i.apk';
      try {
        final sink = OutputFileStream(out);
        try {
          f.writeContent(sink);
        } finally {
          await sink.close();
        }
      } catch (_) {
        throw const AppFileError(AppFileProblem.unreadable);
      }
      final head = _headOfApk(out);
      if (head == null) throw const AppFileError(AppFileProblem.unreadable);
      pieces.add(ApkPiece(path: out, package: head.package, split: head.split, signers: fileSigners(out)));
    }
    return AppFile(pieces, hadObb: hadObb);
  } finally {
    await input.close();
  }
}

ManifestHead? _head(ArchiveFile f) {
  try {
    final bytes = f.readBytes();
    return bytes == null ? null : readManifestHead(bytes);
  } catch (_) {
    throw const AppFileError(AppFileProblem.unreadable);
  }
}

ManifestHead? _headOfApk(String path) {
  final input = InputFileStream(path);
  try {
    final m = ZipDecoder().decodeStream(input).findFile('AndroidManifest.xml');
    return m == null ? null : _head(m);
  } catch (e) {
    if (e is AppFileError) rethrow;
    return null;
  } finally {
    input.closeSync();
  }
}

/// The ABI a split is for, from its name (`config.arm64_v8a`), else null.
String? splitAbi(String? split) {
  const abis = {'armeabi', 'armeabi_v7a', 'arm64_v8a', 'x86', 'x86_64', 'mips', 'mips64', 'riscv64'};
  final last = split?.split('.').last;
  return last != null && abis.contains(last) ? last.replaceAll('_', '-') : null;
}

/// The pieces worth sending to a scooter whose processor runs [abis] (its
/// `ro.product.cpu.abilist`, best first): every one but the ABI splits for
/// other processors. When none of them fits, all go, and Android says why.
List<ApkPiece> piecesFor(List<ApkPiece> pieces, List<String> abis) {
  final fits = pieces.where((p) => abis.contains(splitAbi(p.split))).toList();
  if (fits.isEmpty) return pieces;
  // Only the best of the ABIs on offer: Android takes native code from one.
  final best = abis.firstWhere((a) => fits.any((p) => splitAbi(p.split) == a));
  return [for (final p in pieces) if (splitAbi(p.split) == null || splitAbi(p.split) == best) p];
}
