import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/link/link_config.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/link_handoff.dart';
import 'package:opendash_companion/scooter/operations.dart';

import 'fake_adb.dart';

const _pending = '$kOpenDashInbox/link-pending.json';

LinkConfig _cfg() => LinkConfig.parse(
      '{"v":1,"ttlSec":3600,"rotationId":"cfg-7","transport":"masque","endpoints":["a.example"],"params":{"mtu":1280}}',
    )!;

Map<String, Object?> _sent(FakeAdb adb) =>
    jsonDecode(utf8.decode(adb.pushedBytes['$_pending.part']!)) as Map<String, Object?>;

void main() {
  group('linkPayload', () {
    test('is versioned, from the companion, and carries enabled + config', () {
      final payload = jsonDecode(linkPayload(enabled: true, config: _cfg())) as Map<String, Object?>;
      expect(payload['v'], 1);
      expect(payload['from'], 'companion');
      expect(payload['enabled'], isTrue);
      expect((payload['config'] as Map)['rotationId'], 'cfg-7');
      expect((payload['config'] as Map)['endpoints'], ['a.example']);
    });

    test('omits config when there is none (enable/disable only)', () {
      final payload = jsonDecode(linkPayload(enabled: false)) as Map<String, Object?>;
      expect(payload['enabled'], isFalse);
      expect(payload.containsKey('config'), isFalse);
    });
  });

  group('linkHandoffStep', () {
    test('runs before the launch when OpenDash is already there', () {
      final adb = FakeAdb();
      final step = linkHandoffStep(adb, enabled: true, config: _cfg(), inboxThere: true);
      expect(step.beforeLaunch, isTrue);
      expect(step.step.$1.id, 'link');
    });

    test('stages the link config into OpenDash\'s inbox', () async {
      final adb = FakeAdb();
      final step = linkHandoffStep(adb, enabled: true, config: _cfg(), inboxThere: true, poll: Duration.zero);
      await step.step.$2(step.step.$1, () {});
      expect(adb.log, contains('mv $_pending.part $_pending'));
      expect(_sent(adb)['enabled'], isTrue);
      expect((_sent(adb)['config'] as Map)['transport'], 'masque');
    });

    test('a failed write is a warning, never an error', () async {
      final adb = _PushFails();
      final step = linkHandoffStep(adb, enabled: true, config: _cfg(), inboxThere: true, poll: Duration.zero);
      await expectLater(
        () => step.step.$2(step.step.$1, () {}),
        throwsA(isA<StepWarning>()),
      );
    });
  });

  group('in the install pipeline', () {
    test('with OpenDash there, the link is handed over before the launch', () async {
      final adb = FakeAdb(answers: {'am start': 'Status: ok'});
      final steps = await installOps(
        adb,
        '/c/o.apk',
        makeHome: true,
        link: linkHandoffStep(adb, enabled: true, config: _cfg(), inboxThere: true, poll: Duration.zero),
      ).run().last;
      expect([for (final s in steps) s.id], ['screensaver', 'helper', 'stop', 'install', 'home', 'link', 'launch']);
      expect(steps.every((s) => s.state == StepState.done), isTrue);
      expect(_sent(adb)['enabled'], isTrue);
    });

    test('a failed link write warns but never fails the install', () async {
      final adb = _PushFails()..answers['am start'] = 'Status: ok';
      final op = installOps(
        adb,
        '/c/o.apk',
        makeHome: true,
        link: linkHandoffStep(adb, enabled: true, config: _cfg(), inboxThere: true, poll: Duration.zero),
      );
      final steps = await op.run().last;
      expect(op.failed, isFalse);
      expect(steps.firstWhere((s) => s.id == 'link').state, StepState.warning);
      expect(steps.firstWhere((s) => s.id == 'launch').state, StepState.done);
    });
  });
}

class _PushFails extends FakeAdb {
  @override
  Future<void> push(String localPath, String remotePath, {void Function(int sent, int total)? onProgress}) async {
    log.add('push $remotePath');
    throw const AdbFailure('Lost the connection to the scooter.');
  }
}
