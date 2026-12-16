import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/scooter/diagnostics.dart';
import 'package:opendash_companion/scooter/firmware_block.dart';
import 'package:opendash_companion/scooter/firmware_block_cleanup.dart';
import 'package:opendash_companion/scooter/operations.dart';

import 'fake_adb.dart';
import 'fake_diagnostics.dart';

const _gen3 = '/data/vendor/ola/config/som_service_config.json';
const _gen3Vendor = '/vendor/etc/ola/config/som_service_config.json';
const _gen1 = '/data/ola/config/som_service_config.json';
const _gen1Vendor = '/vendor/etc/config/som_service_config.json';

const _stock = '{"config-name":"ola-service","otam":{"ota_download_threshold_soc":"30","ota_install_threshold_soc":"40"}}';

Future<List<OpStep>> _uninstall(FakeDiagnostics diag, {FakeAdb? adb}) => uninstallOps(
      adb ?? FakeAdb(answers: {'pm uninstall': 'Success', 'cmd package set-home-activity': 'Success'}),
      host: '192.168.1.5',
      diagnostics: (_) => diag,
    ).run().last;

OpStep _step(List<OpStep> steps, String id) => steps.firstWhere((s) => s.id == id);

/// [text] with both thresholds at 101, as OpenDash leaves the file.
String _blockedText(String text) => text
    .replaceFirstMapped(RegExp(r'("ota_download_threshold_soc"[^0-9]*)[0-9]+'), (m) => '${m[1]}101')
    .replaceFirstMapped(RegExp(r'("ota_install_threshold_soc"[^0-9]*)[0-9]+'), (m) => '${m[1]}101');

void main() {
  test('a Gen 3 block with no original is taken off: the copy and the marker go', () async {
    final blocked = _blockedText(_stock);
    final diag = FakeDiagnostics(
      files: {_gen3: blocked, _gen3Vendor: _stock, FirmwareBlock.absent(_gen3): ''},
      locked: {_gen3},
    );
    final steps = await _uninstall(diag);
    expect(_step(steps, 'firmware').state, StepState.done);
    expect(_step(steps, 'firmware').label, kFirmwareBlockStep);
    expect(_step(steps, 'firmware').cause, 'firmware block: gen3: released');
    expect(_step(steps, 'uninstall').state, StepState.done);
    expect(diag.files.keys, [_gen3Vendor]);
    expect(diag.locked, isEmpty);
    expect(diag.writes, [FirmwareBlock.unlockCommand([_gen3, _gen3Vendor]), ...FirmwareBlock.releaseCommands([_gen3, _gen3Vendor], saved: false, absent: true)]);
    expect(diag.closed, isTrue);
  });

  test('a Gen 1 block with a kept original puts the original back', () async {
    final diag = FakeDiagnostics(
      files: {_gen1: _blockedText(_stock), _gen1Vendor: _stock, FirmwareBlock.saved(_gen1): _stock},
      locked: {_gen1},
    );
    final steps = await _uninstall(diag);
    expect(_step(steps, 'firmware').state, StepState.done);
    expect(diag.files[_gen1], _stock);
    expect(diag.files.containsKey(FirmwareBlock.saved(_gen1)), isFalse);
    expect(diag.locked, isEmpty);
  });

  test('nothing of OpenDash there: only reads, and the step passes quietly', () async {
    final diag = FakeDiagnostics(files: {_gen1: _stock, _gen1Vendor: _stock});
    final steps = await _uninstall(diag);
    expect(_step(steps, 'firmware').state, StepState.done);
    expect(_step(steps, 'firmware').detail, isNull);
    expect(_step(steps, 'firmware').cause, 'firmware block: none found');
    expect(diag.writes, isEmpty);
    expect(diag.log, [
      ...FirmwareBlock.readCommands([_gen3, _gen3Vendor]),
      ...FirmwareBlock.readCommands([_gen1, _gen1Vendor]),
    ]);
  });

  test('service unreachable: a warning that updates stay blocked, and the uninstall goes on', () async {
    final diag = FakeDiagnostics(unavailable: 'UNAVAILABLE');
    final adb = FakeAdb(answers: {'pm uninstall': 'Success', 'cmd package set-home-activity': 'Success'});
    final steps = await _uninstall(diag, adb: adb);
    expect(_step(steps, 'firmware').state, StepState.warning);
    expect(_step(steps, 'firmware').detail, kFirmwareBlockStays);
    expect(_step(steps, 'firmware').cause, 'firmware block: unreachable (UNAVAILABLE)');
    expect(_step(steps, 'uninstall').state, StepState.done);
    expect(adb.log, contains('pm uninstall in.abhijithvijayan.opendash'));
  });

  test('a server that runs no commands could hold no block: the step passes', () async {
    final steps = await _uninstall(FakeDiagnostics(unavailable: 'UNIMPLEMENTED'));
    expect(_step(steps, 'firmware').state, StepState.done);
    expect(_step(steps, 'uninstall').state, StepState.done);
  });

  test('a release that fails stops at the failure, warns, and the uninstall goes on', () async {
    final diag = FakeDiagnostics(
      files: {_gen3: _blockedText(_stock), _gen3Vendor: _stock, FirmwareBlock.absent(_gen3): ''},
      locked: {_gen3},
      failOn: (c) => c.startsWith('toybox chattr -i'),
    );
    final steps = await _uninstall(diag);
    expect(_step(steps, 'firmware').state, StepState.warning);
    expect(_step(steps, 'firmware').detail, kFirmwareBlockStays);
    expect(_step(steps, 'uninstall').state, StepState.done);
    expect(diag.writes, ['toybox chattr -i $_gen3', 'rm $_gen3'], reason: 'the unlock failing is tolerated; the locked file then refuses the rm');
    expect(diag.files.containsKey(_gen3), isTrue);
  });

  test('without a host there is no firmware step', () async {
    final steps = await uninstallOps(FakeAdb(answers: {'pm uninstall': 'Success'})).run().last;
    expect(steps.any((s) => s.id == 'firmware'), isFalse);
  });

  test('the diagnostics wire format round-trips', () {
    expect(encodeDiagCommand('ls /x'), [0x0a, 5, ...'ls /x'.codeUnits]);
    expect(decodeDiagReply([0x08, 1, 0x12, 2, 0x68, 0x69]), (ok: true, message: 'hi'));
    expect(decodeDiagReply([0x08, 2]).ok, isFalse);
  });

  test('the verbatim copies (firmware_block.dart, catalog_format.dart) are OpenDash\'s', () {
    final opendash = _openDash();
    if (opendash == null) {
      markTestSkipped('no OpenDash checkout with lib/services/firmware_block.dart (set OPENDASH_DIR)');
      return;
    }
    final r = Process.runSync('dart', ['run', 'tool/catalog_sync.dart', '--check', opendash]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  });
}

/// OPENDASH_DIR, or an `opendash` beside this checkout (or beside the repo
/// this worktree belongs to).
String? _openDash() {
  bool has(String d) => File('$d/lib/services/firmware_block.dart').existsSync();
  final env = Platform.environment['OPENDASH_DIR'];
  if (env != null) return has(env) ? env : null;
  for (var d = Directory.current; d.parent.path != d.path; d = d.parent) {
    final sibling = '${d.parent.path}/opendash';
    if (has(sibling)) return sibling;
  }
  return null;
}
