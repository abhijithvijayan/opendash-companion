import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/firmware_block.dart';
import 'package:opendash_companion/scooter/firmware_block_cleanup.dart';
import 'package:opendash_companion/scooter/firmware_block_status.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/providers.dart';

import 'fake_adb.dart';
import 'fake_diagnostics.dart';

const _gen3 = '/data/vendor/ola/config/som_service_config.json';
const _gen3Vendor = '/vendor/etc/ola/config/som_service_config.json';
const _gen1 = '/data/ola/config/som_service_config.json';
const _gen1Vendor = '/vendor/etc/config/som_service_config.json';

const _stock = '{"config-name":"ola-service","otam":{"ota_download_threshold_soc":"30","ota_install_threshold_soc":"40"}}';
final _blocked = _blockedText(_stock);

/// Every command any read here may send.
final _reads = {for (final p in kServicesConfigPaths) ...FirmwareBlock.readCommands(p)};

class _Shown extends ConnectionNotifier {
  _Shown(this.shown);
  final ConnectionState shown;
  @override
  ConnectionState build() => shown;
}

/// [text] with both thresholds at 101, as OpenDash leaves the file.
String _blockedText(String text) => text
    .replaceFirstMapped(RegExp(r'("ota_download_threshold_soc"[^0-9]*)[0-9]+'), (m) => '${m[1]}101')
    .replaceFirstMapped(RegExp(r'("ota_install_threshold_soc"[^0-9]*)[0-9]+'), (m) => '${m[1]}101');

void main() {
  group('readFirmwareBlock', () {
    Future<(FirmwareBlockState, FakeDiagnostics)> read(FakeDiagnostics d) async => (await readFirmwareBlock(d), d);

    test('Gen 3: blocked and locked', () async {
      final (s, d) = await read(FakeDiagnostics(files: {_gen3: _blocked, _gen3Vendor: _stock}, locked: {_gen3}));
      expect(s, FirmwareBlockState.locked);
      expect(d.writes, isEmpty);
    });

    test('Gen 1: blocked and locked, past the Gen 3 paths', () async {
      final (s, d) = await read(FakeDiagnostics(files: {_gen1: _blocked, _gen1Vendor: _stock}, locked: {_gen1}));
      expect(s, FirmwareBlockState.locked);
      expect(d.log.take(2), ['cat $_gen3', 'cat $_gen3Vendor']);
    });

    test('blocked but not locked', () async {
      final (s, _) = await read(FakeDiagnostics(files: {_gen1: _blocked, _gen1Vendor: _stock}));
      expect(s, FirmwareBlockState.unlocked);
    });

    test('blocked, the lock unreadable: not locked', () async {
      final (s, _) = await read(FakeDiagnostics(files: {_gen1: _blocked}, failOn: (c) => c.contains('lsattr')));
      expect(s, FirmwareBlockState.unlocked);
    });

    test('the /data copy not blocked: off', () async {
      final (s, _) = await read(FakeDiagnostics(files: {_gen1: _stock, _gen1Vendor: _stock}, locked: {_gen1}));
      expect(s, FirmwareBlockState.off);
    });

    test('no /data copy, the /vendor one in force: off (the Gen 3 default)', () async {
      final (s, _) = await read(FakeDiagnostics(files: {_gen3Vendor: _stock}));
      expect(s, FirmwareBlockState.off);
    });

    test('a copy that is not ola-service: unknown', () async {
      final (s, _) = await read(FakeDiagnostics(files: {_gen1: '{"config-name":"other"}'}));
      expect(s, FirmwareBlockState.unknown);
    });

    test('nothing readable: unknown', () async {
      final (s, d) = await read(FakeDiagnostics());
      expect(s, FirmwareBlockState.unknown);
      expect(d.log, ['cat $_gen3', 'cat $_gen3Vendor', 'cat $_gen1', 'cat $_gen1Vendor']);
    });

    for (final reason in ['UNIMPLEMENTED', 'UNAVAILABLE', 'DEADLINE_EXCEEDED']) {
      test('$reason: unavailable', () async {
        final (s, _) = await read(FakeDiagnostics(unavailable: reason));
        expect(s, FirmwareBlockState.unavailable);
      });
    }

    test('a connection that throws: unavailable, and closed', () async {
      expect(await readFirmwareBlockAt('h', (_) => throw const SocketException('no')), FirmwareBlockState.unavailable);
      final d = FakeDiagnostics(files: {_gen1: _blocked}, locked: {_gen1});
      expect(await readFirmwareBlockAt('h', (_) => d), FirmwareBlockState.locked);
      expect(d.closed, isTrue);
    });

    test('only read commands are sent, whatever is found', () async {
      for (final d in [
        FakeDiagnostics(),
        FakeDiagnostics(files: {_gen3: _blocked}, locked: {_gen3}),
        FakeDiagnostics(files: {_gen1: _blocked}),
        FakeDiagnostics(files: {_gen1Vendor: _stock}),
      ]) {
        await readFirmwareBlock(d);
        expect(d.log, everyElement(isIn(_reads)));
        expect(d.writes, isEmpty);
      }
    });
  });

  group('the check after an install', () {
    Future<(OpStep, List<Duration>, int)> check(FakeDiagnostics Function(int n) connect) async {
      final slept = <Duration>[];
      var n = 0;
      final (step, action) = firmwareCheckStep('h', (_) => connect(++n), pause: (d) async => slept.add(d));
      final op = Operation('t', [(step, action)]);
      final steps = await op.run().last;
      return (steps.single, slept, n);
    }

    test('locked on the 3rd read: done after 10 s', () async {
      final (step, slept, n) = await check((n) => n < 3
          ? FakeDiagnostics(files: {_gen1: _stock})
          : FakeDiagnostics(files: {_gen1: _blocked}, locked: {_gen1}));
      expect(step.state, StepState.done);
      expect(step.label, kFirmwareCheckStep);
      expect(step.detail, kFirmwareBlocked);
      expect(n, 3);
      expect(slept, [const Duration(seconds: 5), const Duration(seconds: 5)]);
      expect(step.cause, 'firmware block: locked after 3 reads');
    });

    test('blocked without the lock: done, with the hourly re-check', () async {
      final (step, _, n) = await check((_) => FakeDiagnostics(files: {_gen1: _blocked}));
      expect(step.state, StepState.done);
      expect(step.detail, kFirmwareBlockedUnlocked);
      expect(n, 1);
    });

    test('never blocked: a warning at 60 s', () async {
      final (step, slept, n) = await check((_) => FakeDiagnostics(files: {_gen3Vendor: _stock}));
      expect(step.state, StepState.warning);
      expect(step.detail, kFirmwareNotBlockedYet);
      expect(slept.fold(Duration.zero, (a, b) => a + b), const Duration(seconds: 60));
      expect(n, 13);
    });

    test('nothing readable: a warning at 60 s', () async {
      final (step, _, _) = await check((_) => FakeDiagnostics());
      expect(step.state, StepState.warning);
    });

    test('the service unreachable: a quiet note at once, no warning', () async {
      final (step, slept, _) = await check((_) => FakeDiagnostics(unavailable: 'UNIMPLEMENTED'));
      expect(step.state, StepState.done);
      expect(step.detail, kFirmwareUnreadable);
      expect(slept, isEmpty);
    });

    test('says what it waits for while it waits', () async {
      final said = <String?>[];
      var n = 0;
      final (step, action) = firmwareCheckStep(
        'h',
        (_) => ++n < 3 ? FakeDiagnostics(files: {_gen1: _stock}) : FakeDiagnostics(files: {_gen1: _blocked}, locked: {_gen1}),
        pause: (_) async {},
      );
      await for (final s in Operation('t', [(step, action)]).run()) {
        if (s.single.state == StepState.running) said.add(s.single.detail);
      }
      expect(said, contains(kFirmwareWaiting));
      expect(step.detail, kFirmwareBlocked);
    });

    test('the connection dropped after a good read: said so, never "can\'t be read"', () async {
      final (step, _, n) = await check((n) => n <= 5
          ? FakeDiagnostics(files: {_gen1: _stock})
          : FakeDiagnostics(unavailable: 'DEADLINE_EXCEEDED'));
      expect(step.state, StepState.warning);
      expect(step.detail, kFirmwareCheckLost);
      expect(n, 5 + 3);
      expect(step.cause, 'firmware block: unavailable after 8 reads, off before');
    });

    test('the connection back within three reads: the check goes on', () async {
      final (step, _, n) = await check((n) => switch (n) {
        1 => FakeDiagnostics(files: {_gen1: _stock}),
        2 || 3 => FakeDiagnostics(unavailable: 'UNAVAILABLE'),
        _ => FakeDiagnostics(files: {_gen1: _blocked}, locked: {_gen1}),
      });
      expect(step.state, StepState.done);
      expect(step.detail, kFirmwareBlocked);
      expect(n, 4);
    });

    test('is the last step of an install with a scooter address, and never fails it', () async {
      final adb = FakeAdb(answers: {'cmd package set-home-activity': 'Success', 'am start': 'Status: ok'});
      final d = FakeDiagnostics(files: {_gen1: _blocked}, locked: {_gen1});
      final op = installOps(adb, '/c/o.apk', makeHome: true, settle: Duration.zero, host: 'h', diagnostics: (_) => d);
      expect(op.steps.last.id, 'firmware-check');
      final steps = await op.run().last;
      expect(steps.where((s) => s.state == StepState.failed), isEmpty);
      expect(steps.last.state, StepState.done);
      expect(steps.last.detail, kFirmwareBlocked);
      expect(d.writes, isEmpty);
      expect(installOps(adb, '/c/o.apk', makeHome: true).steps.map((s) => s.id), isNot(contains('firmware-check')));
    });
  });

  group('the scooter screen row', () {
    test('its words', () {
      expect(firmwareBlockRowText(FirmwareBlockState.locked), 'Blocked');
      expect(firmwareBlockRowText(FirmwareBlockState.unlocked), 'Blocked (not locked)');
      expect(firmwareBlockRowText(FirmwareBlockState.off), 'Not blocked');
      expect(firmwareBlockRowText(FirmwareBlockState.unknown), 'Unknown');
      expect(firmwareBlockRowText(FirmwareBlockState.unavailable), isNull);
      expect(firmwareBlockRowText(null), isNull);
    });

    test('read once for the connected scooter; the outcome logged, never the file', () async {
      final tmp = Directory.systemTemp.createTempSync('fw');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final log = AppLog(File('${tmp.path}/companion.log'));
      var connects = 0;
      final d = FakeDiagnostics(files: {_gen1: _blocked}, locked: {_gen1});
      final c = ProviderContainer(overrides: [
        connectionProvider.overrideWith(() => _Shown(const ConnectionState(
              host: '10.1.1.5',
              outcome: ConnectOutcome.ok,
              status: ScooterStatus(isOlaHeadUnit: true),
            ))),
        diagnosticsProvider.overrideWithValue((_) {
          connects++;
          return d;
        }),
        appLogProvider.overrideWithValue(log),
      ]);
      addTearDown(c.dispose);
      final sub = c.listen(firmwareBlockStatusProvider, (_, _) {});
      addTearDown(sub.close);
      final s = await c.read(firmwareBlockStatusProvider.future);
      expect(firmwareBlockRowText(s), 'Blocked');
      expect(connects, 1);
      final text = log.file.readAsStringSync();
      expect(text, contains('firmware block: locked'));
      expect(text, isNot(contains('ota_')));
      expect(d.writes, isEmpty);
    });

    test('nothing connected: no read, no row', () async {
      var connects = 0;
      final c = ProviderContainer(overrides: [
        diagnosticsProvider.overrideWithValue((_) {
          connects++;
          return FakeDiagnostics();
        }),
      ]);
      addTearDown(c.dispose);
      final sub = c.listen(firmwareBlockStatusProvider, (_, _) {});
      addTearDown(sub.close);
      expect(await c.read(firmwareBlockStatusProvider.future), isNull);
      expect(connects, 0);
    });
  });
}
