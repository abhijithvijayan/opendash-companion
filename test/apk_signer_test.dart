import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/apk_signer.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';

import 'fake_adb.dart';

Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little);
Uint8List _u64(int v) => Uint8List(8)..buffer.asByteData().setUint64(0, v, Endian.little);
Uint8List _cat(List<List<int>> parts) => Uint8List.fromList([for (final p in parts) ...p]);
Uint8List _lp(List<int> b) => _cat([_u32(b.length), b]);

/// The tail of an APK: some entries, a signing block whose v2 (or [schemeId])
/// signer carries [cert], the central directory and its end record.
Uint8List fakeApk(List<int> cert, {int schemeId = 0x7109871a, bool block = true}) {
  final signedData = _cat([_lp(_lp([1, 2, 3])), _lp(_lp(cert))]);
  final signer = _lp(_cat([_lp(signedData), _lp([]), _lp([])]));
  final scheme = _lp(signer);
  final pair = _cat([_u64(4 + scheme.length), _u32(schemeId), scheme]);
  final size = pair.length + 8 + 16;
  final sigBlock = _cat([_u64(size), pair, _u64(size), ascii.encode('APK Sig Block 42')]);
  final entries = Uint8List.fromList(List.filled(300, 7));
  final cdOffset = entries.length + (block ? sigBlock.length : 0);
  final cd = Uint8List.fromList(List.filled(46, 9));
  final eocd = Uint8List(22);
  eocd.buffer.asByteData()
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint32(12, cd.length, Endian.little)
    ..setUint32(16, cdOffset, Endian.little);
  return _cat([entries, if (block) sigBlock, cd, eocd]);
}

/// Answers `tail -c N`, `tail -c +N | head -c M` and `| base64` the way the
/// head unit's toybox does, from [apk].
ShellReply? toybox(String cmd, Uint8List apk) {
  if (!cmd.endsWith(' | base64')) return null;
  var out = apk;
  final from = RegExp(r'tail -c \+(\d+)').firstMatch(cmd);
  final last = RegExp(r'tail -c (\d+) ').firstMatch(cmd);
  if (from != null) out = Uint8List.sublistView(out, int.parse(from[1]!) - 1);
  if (last != null) {
    final n = int.parse(last[1]!);
    out = Uint8List.sublistView(out, out.length > n ? out.length - n : 0);
  }
  final head = RegExp(r'head -c (\d+)').firstMatch(cmd);
  if (head != null) out = Uint8List.sublistView(out, 0, int.parse(head[1]!).clamp(0, out.length));
  // toybox wraps at 76 columns.
  final b64 = base64.encode(out);
  return ShellReply(
    output: [for (var i = 0; i < b64.length; i += 76) b64.substring(i, (i + 76).clamp(0, b64.length))].join('\n'),
    exitCode: 0,
  );
}

void main() {
  final cert = utf8.encode('a certificate');
  final certSha = sha256.convert(cert).toString();

  Future<List<String>?> signers(Uint8List apk, {String pmPath = 'package:/data/app/x==/base.apk\n'}) {
    final adb = FakeAdb(answers: {'pm path': pmPath}, onShell: (c) => toybox(c, apk));
    return installedSigners(adb.shell, 'x');
  }

  test('reads the signer from a v2 block', () async {
    expect(await signers(fakeApk(cert)), [certSha]);
  });

  test('reads the signer from a v3 block', () async {
    expect(await signers(fakeApk(cert, schemeId: 0xf05368c0)), [certSha]);
  });

  test('an APK without a signing block, or no path, is unchecked', () async {
    expect(await signers(fakeApk(cert, block: false)), isNull);
    expect(await signers(fakeApk(cert), pmPath: ''), isNull);
  });

  test('a shell without base64 leaves it unchecked', () async {
    final adb = FakeAdb(
      answers: {'pm path': 'package:/data/app/x/base.apk'},
      onShell: (c) => c.endsWith('base64') ? ShellReply(output: 'base64: not found', exitCode: 127) : null,
    );
    expect(await installedSigners(adb.shell, 'x'), isNull);
  });

  test('pm path picks base.apk of a split app', () {
    expect(parsePmPath('package:/data/app/a/split_config.arm64_v8a.apk\npackage:/data/app/a/base.apk\n'), '/data/app/a/base.apk');
    expect(parsePmPath(''), isNull);
  });

  test('checkSigner', () {
    final brave = knownApps['com.brave.browser']!;
    expect(checkSigner(brave, [brave.signer.toUpperCase()]), SignerCheck.genuine);
    expect(checkSigner(brave, [certSha]), SignerCheck.mismatch);
    expect(checkSigner(brave, null), SignerCheck.unchecked);
  });

  test('readStatus checks apps OpenDash offers, and only those', () async {
    final apk = fakeApk(cert);
    final adb = FakeAdb(
      answers: {
        'pm path com.olaelectric.hmiclient': 'package:/system/priv-app/HMIClient/HMIClient.apk',
        'pm path com.brave.browser': 'package:/data/app/brave/base.apk',
        'pm list packages -3': 'package:com.brave.browser\npackage:com.example.mod\n',
        'dumpsys package com.brave.browser': '    versionName=1.100.59\n',
      },
      onShell: (c) => toybox(c, apk),
    );
    final s = await readStatus(adb);
    expect(s.otherApps.map((a) => (a.package, a.signer)), [
      ('com.brave.browser', SignerCheck.mismatch),
      ('com.example.mod', null),
    ]);
    expect(adb.log.where((c) => c.contains('com.example.mod')), ['dumpsys package com.example.mod']);
  });

  test("an app under OpenDash's developer's name is checked against OpenDash's key; the helper is listed, apart", () async {
    final apk = fakeApk(cert);
    final adb = FakeAdb(
      answers: {
        'pm path com.olaelectric.hmiclient': 'package:/system/priv-app/HMIClient/HMIClient.apk',
        'pm path in.abhijithvijayan.lookalike': 'package:/data/app/l/base.apk',
        'pm path in.abhijithvijayan.opendash.helper': 'package:/data/app/h/base.apk',
        'pm list packages -3': 'package:in.abhijithvijayan.lookalike\npackage:in.abhijithvijayan.opendash.helper\npackage:com.example.mod\n',
        'dumpsys package in.abhijithvijayan.opendash.helper': '    versionName=1.0\n',
      },
      onShell: (c) => toybox(c, apk),
    );
    final s = await readStatus(adb);
    expect(s.otherApps.map((a) => (a.package, a.signer, a.isHelper)), [
      ('in.abhijithvijayan.opendash.helper', SignerCheck.mismatch, true),
      ('in.abhijithvijayan.lookalike', SignerCheck.mismatch, false),
      ('com.example.mod', null, false),
    ]);
    expect(s.otherApps[1].fromOpenDashDeveloper, isTrue);
    expect(s.otherApps[2].fromOpenDashDeveloper, isFalse);
  });

  test("the developer's prefix comes from OpenDash's package; the companion is not counted", () {
    expect(kOpenDashDeveloperPrefix, 'in.abhijithvijayan.');
    expect(byOpenDashDeveloper('in.abhijithvijayan.maps'), isTrue);
    expect(byOpenDashDeveloper('in.abhijithvijayan.opendash.companion'), isFalse);
    expect(byOpenDashDeveloper('in.abhijithvijayanx.maps'), isFalse);
  });

  test('an OpenDash not signed with its release key is reported', () async {
    final adb = FakeAdb(
      answers: {
        'pm path com.olaelectric.hmiclient': 'package:/system/priv-app/HMIClient/HMIClient.apk',
        'pm path in.abhijithvijayan.opendash': 'package:/data/app/o/base.apk',
        'pm list packages -3': 'package:in.abhijithvijayan.opendash\n',
        'dumpsys package in.abhijithvijayan.opendash': '    versionCode=50000 minSdk=24\n    versionName=0.5.0\n',
      },
      onShell: (c) => toybox(c, fakeApk(cert)),
    );
    expect((await readStatus(adb)).openDashSigner, SignerCheck.mismatch);
  });

  group('flagged apps', () {
    tearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));

    void flag(Map<String, Object?> entry) {
      final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
      CompanionCatalog.useBundledForTest(
        jsonEncode({
          ...doc,
          'flagged': [entry],
        }),
      );
    }

    FakeAdb scooter(String listed) => FakeAdb(
      answers: {'pm path com.olaelectric.hmiclient': 'package:/system/priv-app/HMIClient/HMIClient.apk', 'pm path': 'package:/data/app/x/base.apk', 'pm list packages -3': listed},
      onShell: (c) => toybox(c, fakeApk(cert)),
    );

    test('by package prefix, without reading the APK', () async {
      flag({
        'id': 'm',
        'name': 'Mods',
        'reason': 'Not from OpenDash.',
        'packagePrefixes': ['com.mods.'],
      });
      final adb = scooter('package:com.mods.home\npackage:com.example.ok\n');
      final s = await readStatus(adb);
      expect(s.otherApps.map((a) => (a.package, a.flag?['id'])), [('com.mods.home', 'm'), ('com.example.ok', null)]);
      expect(adb.log.where((c) => c.contains('base64')), isEmpty);
    });

    test('by signing certificate, whatever the package is called', () async {
      flag({
        'id': 'm',
        'name': 'Mods',
        'reason': 'Not from OpenDash.',
        'signers': [certSha],
      });
      final s = await readStatus(scooter('package:com.renamed.player\n'));
      expect(s.otherApps.single.flag?['reason'], 'Not from OpenDash.');
    });
  });
}
