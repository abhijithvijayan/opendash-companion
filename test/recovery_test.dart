import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/recovery.dart';

import 'fake_adb.dart';

ShellReply _present(bool there) => ShellReply(output: there ? 'package:/data/app/x.apk' : '', exitCode: there ? 0 : 1);

FakeAdb _scooter({required bool openDash, required bool helper}) => FakeAdb(
      onShell: (cmd) {
        if (cmd == 'pm path $kOpenDashPackage') return _present(openDash);
        if (cmd == 'pm path $kHelperPackage') return _present(helper);
        return null;
      },
    );

void main() {
  group('packagePresent', () {
    test('reads pm path output', () async {
      expect(await packagePresent(_scooter(openDash: true, helper: true), kOpenDashPackage), isTrue);
      expect(await packagePresent(_scooter(openDash: false, helper: true), kOpenDashPackage), isFalse);
    });
  });

  group('missingComponents', () {
    test('nothing missing when the whole set is present', () async {
      expect(await missingComponents(_scooter(openDash: true, helper: true)), isEmpty);
    });

    test('a removed helper is reported', () async {
      expect(await missingComponents(_scooter(openDash: true, helper: false)), [ManagedComponent.helper]);
    });

    test('OpenDash comes before its helper when both are gone', () async {
      expect(
        await missingComponents(_scooter(openDash: false, helper: false)),
        [ManagedComponent.openDash, ManagedComponent.helper],
      );
    });

    test('only checks the managed subset asked for', () async {
      final missing = await missingComponents(
        _scooter(openDash: false, helper: false),
        managed: const {ManagedComponent.helper},
      );
      expect(missing, [ManagedComponent.helper]);
    });

    test('a component whose check fails is assumed present (no surprise reinstall)', () async {
      final adb = FakeAdb(onShell: (cmd) {
        if (cmd == 'pm path $kOpenDashPackage') return _present(true);
        if (cmd == 'pm path $kHelperPackage') throw const AdbFailure('Lost the connection to the scooter.');
        return null;
      });
      expect(await missingComponents(adb), isEmpty);
    });
  });

  group('recoveryFor', () {
    test('nothing to do', () {
      expect(recoveryFor(const []), RecoveryAction.none);
    });
    test('helper alone missing -> put the helper back', () {
      expect(recoveryFor(const [ManagedComponent.helper]), RecoveryAction.helperOnly);
    });
    test('OpenDash missing -> set the whole dashboard up again', () {
      expect(recoveryFor(const [ManagedComponent.openDash]), RecoveryAction.fullSetup);
      expect(recoveryFor(const [ManagedComponent.openDash, ManagedComponent.helper]), RecoveryAction.fullSetup);
    });
  });
}
