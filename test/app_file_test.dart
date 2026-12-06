import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/scooter/app_file.dart';

// test/fixtures/apps: tiny APKs with no code, built from a manifest alone
// with `aapt2 link` (package com.example.app, com.example.other in
// other.apk) and signed with apksigner using throwaway keys made for them:
// "CN=Test Signer A" signs all but xxhdpi_b.apk, which "CN=Test Signer B"
// signs. base.apk is the base; the others are config splits.
const kSignerA = 'a25aed5278e6476a398ebe32fca6fd403cef965b2101012562d48084f0f657b9';
const kSignerB = '3ce96d763c15368471ae57e678f0c94340de3bae10d49d3049525ef4d1e8df71';

Uint8List fixture(String name) => File('test/fixtures/apps/$name.apk').readAsBytesSync();

/// A zip of [entries] (name -> bytes), as a bundle is.
String writeZip(Directory dir, String name, Map<String, List<int>> entries) {
  final a = Archive();
  for (final e in entries.entries) {
    a.addFile(ArchiveFile.bytes(e.key, e.value));
  }
  final path = '${dir.path}/$name';
  File(path).writeAsBytesSync(ZipEncoder().encode(a));
  return path;
}

/// A compiled manifest with a UTF-8 string pool (aapt2's are UTF-16).
Uint8List utf8Manifest(String package, {String? split}) {
  final strings = ['manifest', 'package', 'split', package, ?split];
  final data = BytesBuilder();
  final offsets = <int>[];
  for (final s in strings) {
    offsets.add(data.length);
    final b = utf8.encode(s);
    data.add([s.length, b.length, ...b, 0]);
  }
  while (data.length % 4 != 0) {
    data.addByte(0);
  }
  ByteData u32s(List<int> v) {
    final d = ByteData(v.length * 4);
    for (final (i, x) in v.indexed) {
      d.setUint32(i * 4, x, Endian.little);
    }
    return d;
  }

  final poolHeader = 28 + offsets.length * 4;
  final pool = BytesBuilder()
    ..add((ByteData(8)
          ..setUint16(0, 0x0001, Endian.little)
          ..setUint16(2, 28, Endian.little)
          ..setUint32(4, poolHeader + data.length, Endian.little))
        .buffer
        .asUint8List())
    ..add(u32s([strings.length, 0, 0x100, poolHeader, 0]).buffer.asUint8List())
    ..add(u32s(offsets).buffer.asUint8List())
    ..add(data.toBytes());
  final attrs = <List<int>>[
    [1, 3],
    if (split != null) [2, 4],
  ];
  final el = ByteData(36 + attrs.length * 20)
    ..setUint16(0, 0x0102, Endian.little)
    ..setUint16(2, 16, Endian.little)
    ..setUint32(4, 36 + attrs.length * 20, Endian.little)
    ..setUint32(16, 0xffffffff, Endian.little)
    ..setUint32(20, 0, Endian.little)
    ..setUint16(24, 20, Endian.little)
    ..setUint16(26, 20, Endian.little)
    ..setUint16(28, attrs.length, Endian.little);
  for (final (i, a) in attrs.indexed) {
    final o = 36 + i * 20;
    el
      ..setUint32(o, 0xffffffff, Endian.little)
      ..setUint32(o + 4, a[0], Endian.little)
      ..setUint32(o + 8, a[1], Endian.little)
      ..setUint16(o + 12, 8, Endian.little)
      ..setUint8(o + 15, 0x03)
      ..setUint32(o + 16, a[1], Endian.little);
  }
  final body = BytesBuilder()
    ..add(pool.toBytes())
    ..add(el.buffer.asUint8List());
  final head = ByteData(8)
    ..setUint16(0, 0x0003, Endian.little)
    ..setUint16(2, 8, Endian.little)
    ..setUint32(4, 8 + body.length, Endian.little);
  return Uint8List.fromList([...head.buffer.asUint8List(), ...body.toBytes()]);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('app-file-test'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('manifest', () {
    test('a UTF-8 string pool reads too', () {
      expect(readManifestHead(utf8Manifest('com.example.app')), (package: 'com.example.app', split: null));
      expect(readManifestHead(utf8Manifest('com.example.app', split: 'config.xxhdpi')),
          (package: 'com.example.app', split: 'config.xxhdpi'));
    });

    test('anything else is no manifest', () {
      expect(readManifestHead(Uint8List.fromList(utf8.encode('<manifest package="x"/>'))), isNull);
      expect(readManifestHead(Uint8List(3)), isNull);
    });
  });

  test('one APK: its package and signer, from the file itself', () async {
    final f = await openAppFile('test/fixtures/apps/base.apk', dir);
    final p = f.pieces.single;
    expect((p.package, p.isBase, p.signers?.join(), p.path), ('com.example.app', true, kSignerA, 'test/fixtures/apps/base.apk'));
    expect(f.hadObb, isFalse);
    expect(dir.listSync(), isEmpty, reason: 'nothing copied for a single APK');
  });

  test('a split on its own reads as a split', () async {
    final f = await openAppFile('test/fixtures/apps/arm64.apk', dir);
    expect(f.pieces.single.split, 'config.arm64_v8a');
  });

  test('a bundle: base and splits copied out under neutral names', () async {
    final path = writeZip(dir, 'b.apkm', {
      'base.apk': fixture('base'),
      'split_config.arm64_v8a.apk': fixture('arm64'),
      'split_config.xxhdpi.apk': fixture('xxhdpi'),
      'info.json': utf8.encode('{}'),
    });
    final f = await openAppFile(path, Directory('${dir.path}/work'));
    expect([for (final p in f.pieces) (p.package, p.split, p.signers?.join())], [
      ('com.example.app', null, kSignerA),
      ('com.example.app', 'config.arm64_v8a', kSignerA),
      ('com.example.app', 'config.xxhdpi', kSignerA),
    ]);
    expect([for (final p in f.pieces) p.path.split('/').last], ['0.apk', '1.apk', '2.apk']);
  });

  test('an .apks from bundletool: the splits, not the whole-app builds beside them', () async {
    final path = writeZip(dir, 'b.apks', {
      'toc.pb': [1, 2, 3],
      'splits/base-master.apk': fixture('base'),
      'splits/base-xxhdpi.apk': fixture('xxhdpi'),
      'standalones/standalone-xxhdpi.apk': fixture('base'),
    });
    final f = await openAppFile(path, Directory('${dir.path}/work'));
    expect([for (final p in f.pieces) p.split], [null, 'config.xxhdpi']);
  });

  test('an .xapk: its APKs, with the game data noted and left out', () async {
    final path = writeZip(dir, 'b.xapk', {
      'manifest.json': utf8.encode('{"package_name":"com.example.app"}'),
      'icon.png': [0x89, 0x50],
      'com.example.app.apk': fixture('base'),
      'config.armeabi_v7a.apk': fixture('armv7'),
      'Android/obb/com.example.app/main.7.com.example.app.obb': List.filled(64, 1),
    });
    final f = await openAppFile(path, Directory('${dir.path}/work'));
    expect(f.pieces.length, 2);
    expect(f.hadObb, isTrue);
  });

  test('mismatched pieces are read as they are, for the decision to refuse', () async {
    final path = writeZip(dir, 'b.apks', {
      'base.apk': fixture('base'),
      'a.apk': fixture('other'),
      'b.apk': fixture('xxhdpi_b'),
    });
    final f = await openAppFile(path, Directory('${dir.path}/work'));
    expect([for (final p in f.pieces) (p.package, p.signers?.join())], [
      ('com.example.app', kSignerA),
      ('com.example.other', kSignerA),
      ('com.example.app', kSignerB),
    ]);
  });

  test('not a zip, or a zip with no app in it, is not an app', () async {
    final text = '${dir.path}/notes.apk';
    File(text).writeAsStringSync('not an app at all');
    final zip = writeZip(dir, 'photos.xapk', {'a.jpg': [1, 2, 3]});
    for (final p in [text, zip]) {
      await expectLater(openAppFile(p, dir), throwsA(isA<AppFileError>().having((e) => e.problem, 'problem', AppFileProblem.notAnApp)));
    }
  });

  test('a bundle whose APK is no APK cannot be read', () async {
    final path = writeZip(dir, 'b.apkm', {'base.apk': utf8.encode('garbage')});
    await expectLater(openAppFile(path, Directory('${dir.path}/work')),
        throwsA(isA<AppFileError>().having((e) => e.problem, 'problem', AppFileProblem.unreadable)));
  });

  test('a locked bundle cannot be read', () async {
    final a = Archive()..addFile(ArchiveFile.bytes('base.apk', fixture('base')));
    final path = '${dir.path}/locked.apkm';
    File(path).writeAsBytesSync(ZipEncoder(password: 'secret').encode(a));
    await expectLater(openAppFile(path, Directory('${dir.path}/work')),
        throwsA(isA<AppFileError>().having((e) => e.problem, 'problem', AppFileProblem.unreadable)));
  });

  group('pieces for the scooter', () {
    ApkPiece p(String? split) => ApkPiece(path: '$split', package: 'com.example.app', split: split);
    final pieces = [p(null), p('config.arm64_v8a'), p('config.armeabi_v7a'), p('config.x86'), p('config.xxhdpi'), p('config.en')];

    test('only the best ABI the scooter runs, and every other split', () {
      expect([for (final x in piecesFor(pieces, ['arm64-v8a', 'armeabi-v7a', 'armeabi'])) x.split],
          [null, 'config.arm64_v8a', 'config.xxhdpi', 'config.en']);
      expect([for (final x in piecesFor(pieces, ['armeabi-v7a', 'armeabi'])) x.split],
          [null, 'config.armeabi_v7a', 'config.xxhdpi', 'config.en']);
    });

    test('none that fits: all go, and Android says why', () {
      expect(piecesFor(pieces, ['riscv64']).length, pieces.length);
      expect(piecesFor(pieces, const []).length, pieces.length);
    });
  });
}
