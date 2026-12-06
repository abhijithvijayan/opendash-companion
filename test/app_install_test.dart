import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/app_file.dart';
import 'package:opendash_companion/scooter/app_install.dart';
import 'package:opendash_companion/scooter/catalog_bundled.g.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/pm_errors.dart';

import 'app_file_test.dart' show kSignerA, kSignerB;
import 'fake_adb.dart';

const _pkg = 'com.example.app';

ApkInfo info(String pkg, {int versionCode = 7, List<String> certs = const [kSignerA]}) =>
    ApkInfo(packageName: pkg, versionName: '1.0', versionCode: versionCode, certSha256: certs, label: 'Example');

ApkPiece piece(String pkg, {String? split, List<String>? signers = const [kSignerA]}) =>
    ApkPiece(path: '/x/${split ?? 'base'}.apk', package: pkg, split: split, signers: signers);

Refusal? kindOf(AppVerdict v) => v is Refuse ? v.kind : null;

void main() {
  AppVerdict decide(List<ApkPiece> pieces, {ApkInfo? base, ScooterCopy scooter = ScooterCopy.none, List<Map<String, Object?>> flagged = const []}) =>
      decideAppInstall(pieces: pieces, base: base ?? info(pieces.firstWhere((p) => p.isBase, orElse: () => pieces.first).package), flagged: flagged, scooter: scooter);

  group('decision', () {
    test('an app the scooter does not have, one APK or a bundle: install', () {
      expect(decide([piece(_pkg)]), isA<InstallApp>());
      expect(decide([piece(_pkg), piece(_pkg, split: 'config.xxhdpi'), piece(_pkg, split: 'config.arm64_v8a', signers: null)]), isA<InstallApp>());
    });

    test('the same or an older build on the scooter: install over it', () {
      expect(decide([piece(_pkg)], scooter: const ScooterCopy(installed: true, versionCode: 7)), isA<InstallApp>());
      expect(decide([piece(_pkg)], scooter: const ScooterCopy(installed: true, versionCode: 3)), isA<InstallApp>());
    });

    test('a newer build on the scooter: asked a second time', () {
      final v = decide([piece(_pkg)], scooter: const ScooterCopy(installed: true, versionCode: 9, versionName: '2.0'));
      expect(v, isA<ConfirmDowngrade>().having((d) => d.installedVersion, 'installed', '2.0'));
    });

    test('a bundle without its base, or with two', () {
      expect(kindOf(decide([piece(_pkg, split: 'config.xxhdpi')])), Refusal.noBase);
      expect(kindOf(decide([piece(_pkg), piece(_pkg)])), Refusal.mismatched);
    });

    test('pieces of another app, or signed by someone else', () {
      expect(kindOf(decide([piece(_pkg), piece('com.example.other', split: 'config.xxhdpi')])), Refusal.mismatched);
      expect(kindOf(decide([piece(_pkg), piece(_pkg, split: 'config.xxhdpi', signers: [kSignerB])])), Refusal.mismatched);
    });

    test("what Android couldn't read, or nothing at all", () {
      expect(kindOf(decideAppInstall(pieces: [piece(_pkg)], base: null, flagged: const [])), Refusal.unreadable);
      expect(kindOf(decideAppInstall(pieces: const [], base: null, flagged: const [])), Refusal.notAnApp);
      expect(kindOf(decide([piece(_pkg)], base: info('x; reboot'))), Refusal.unreadable, reason: 'no valid package name reaches a shell line');
    });

    test('OpenDash, its helper and this app: their own way in', () {
      for (final (p, says) in [(kOpenDashPackage, kOwnOpenDash), (kHelperPackage, kOwnHelper), (kCompanionPackage, kOwnCompanion)]) {
        final v = decide([piece(p)]);
        expect(kindOf(v), Refusal.openDash, reason: p);
        expect((v as Refuse).message, says);
      }
    });

    test("the scooter's own software, by name or because the scooter has it as a system app", () {
      for (final p in ['com.olaelectric.hmiclient', 'com.olaelectric.anything', 'com.android.hmiserverapp', 'com.android.settings', 'android', 'com.quectel.x']) {
        expect(kindOf(decide([piece(p)])), Refusal.scooterSoftware, reason: p);
      }
      expect(kindOf(decide([piece(_pkg)], scooter: const ScooterCopy(installed: true, system: true, versionCode: 1))), Refusal.scooterSoftware);
    });

    test("a flagged app is refused with the catalogue's own reason, by package or by any piece's signer", () {
      const flag = {'id': 'f', 'name': 'F', 'reason': 'Not safe.', 'signers': [kSignerB], 'packagePrefixes': ['com.flagged.']};
      final byName = decide([piece('com.flagged.home')], flagged: [flag]);
      expect((kindOf(byName), (byName as Refuse).message), (Refusal.flagged, 'Not safe.'));
      expect(kindOf(decide([piece(_pkg)], base: info(_pkg, certs: [kSignerB]), flagged: [flag])), Refusal.flagged);
      expect(kindOf(decide([piece(_pkg, signers: [kSignerA, kSignerB])], flagged: [flag])), Refusal.flagged);
    });
  });

  group('the bundled catalogue', () {
    final flagged = parseCatalog(kBundledCatalogJson)!.flagged;
    final entry = flagged.firstWhere((f) => (f['packagePrefixes'] as List?)?.isNotEmpty ?? false);
    final prefix = (entry['packagePrefixes'] as List).first as String;
    final signers = [for (final s in entry['signers'] as List) s as String];

    test('has a flagged entry with a package prefix and signers to test', () {
      expect(signers, hasLength(greaterThanOrEqualTo(2)));
      expect(prefix, isNotEmpty);
    });

    test('an app under its package prefix is refused, with its reason', () {
      final v = decideAppInstall(pieces: [piece('${prefix}home')], base: info('${prefix}home', certs: const []), flagged: flagged);
      expect((kindOf(v), (v as Refuse).message), (Refusal.flagged, entry['reason']));
    });

    test('an app signed by any of its keys is refused, whatever its package', () {
      for (final s in signers) {
        final v = decideAppInstall(pieces: [piece(_pkg, signers: [s])], base: info(_pkg, certs: [s]), flagged: flagged);
        expect(kindOf(v), Refusal.flagged, reason: s);
      }
    });

    test('an app with neither installs', () {
      expect(decideAppInstall(pieces: [piece(_pkg)], base: info(_pkg), flagged: flagged), isA<InstallApp>());
    });
  });

  group('what the scooter has', () {
    test('nothing under the package', () async {
      final c = await readScooterCopy(FakeAdb(), _pkg);
      expect(c.installed, isFalse);
    });

    test('an app installed on top, with its version', () async {
      final adb = FakeAdb(answers: {
        'pm path $_pkg': 'package:/data/app/$_pkg-1/base.apk\npackage:/data/app/$_pkg-1/split_config.xxhdpi.apk\n',
        'pm list packages -s': 'package:android\npackage:com.olaelectric.hmiclient\n',
        'dumpsys package $_pkg': '    versionCode=12 minSdk=29 targetSdk=33\n    versionName=1.2\n',
      });
      final c = await readScooterCopy(adb, _pkg);
      expect((c.installed, c.system, c.versionCode, c.versionName), (true, false, 12, '1.2'));
    });

    test('a system app, where it lives or updated since', () async {
      final inSystem = FakeAdb(answers: {'pm path $_pkg': 'package:/system/priv-app/X/X.apk\n'});
      expect((await readScooterCopy(inSystem, _pkg)).system, isTrue);
      final updated = FakeAdb(answers: {
        'pm path $_pkg': 'package:/data/app/$_pkg-2/base.apk\n',
        'pm list packages -s': 'package:android\npackage:$_pkg\n',
      });
      expect((await readScooterCopy(updated, _pkg)).system, isTrue);
    });

    test('a package name that is not one is never put in a shell line', () async {
      final adb = FakeAdb();
      expect((await readScooterCopy(adb, 'x;reboot')).installed, isFalse);
      expect(adb.log, isEmpty);
    });

    test("the scooter's ABIs, best first", () async {
      expect(await readAbis(FakeAdb(answers: {'getprop ro.product.cpu.abilist': 'arm64-v8a,armeabi-v7a,armeabi\n'})),
          ['arm64-v8a', 'armeabi-v7a', 'armeabi']);
    });
  });

  group('install', () {
    test('one APK through the installer, as an update', () async {
      final adb = FakeAdb();
      final op = appInstallOps(adb, ['/x/base.apk'], downgrade: false, doneNote: 'Installed Example.');
      await op.run().last;
      expect(op.failed, isFalse);
      expect(adb.log, ['install /x/base.apk -r']);
      expect(op.doneNote, 'Installed Example.');
    });

    test('a bundle in one session; a downgrade only with -d', () async {
      final adb = FakeAdb();
      await appInstallOps(adb, ['/x/0.apk', '/x/1.apk'], downgrade: true, doneNote: '').run().last;
      expect(adb.log, ['install-multiple 2 -r -d']);
    });

    test("a refusal in plain words, the log keeping only Android's code", () async {
      final adb = FakeAdb(installError: const InstallFailure('Failure [INSTALL_FAILED_NO_MATCHING_ABIS: Failed to extract native libraries, res=-113]'));
      final op = appInstallOps(adb, ['/x/base.apk'], downgrade: false, doneNote: 'Installed Example.');
      await op.run().last;
      expect(op.failed, isTrue);
      expect(op.steps.single.detail, contains("scooter's processor"));
      expect(op.steps.single.cause, 'InstallFailure: INSTALL_FAILED_NO_MATCHING_ABIS');
    });

    test('names no app in what the log keeps', () {
      final op = appInstallOps(FakeAdb(), ['/x/base.apk'], downgrade: false, doneNote: 'Installed Example.');
      expect(op.title, isNot(contains('Example')));
      expect(op.steps.map((s) => s.label).join(), isNot(contains('Example')));
      expect(describeAppInstall(package: _pkg, versionCode: 7, pieces: 3, outcome: 'refused (${Refusal.flagged.name})'),
          'install an app: $_pkg versionCode 7 3 pieces refused (flagged)');
      expect(describeAppInstall(outcome: 'refused (notAnApp)'), 'install an app: refused (notAnApp)');
    });
  });

  test("Android's common refusals in plain words", () {
    String says(String code) => explainAppInstallFailure('Failure [$code: details]');
    expect(says('INSTALL_FAILED_OLDER_SDK'), contains('newer version of Android'));
    expect(says('INSTALL_FAILED_MISSING_SPLIT'), contains('whole bundle'));
    expect(says('INSTALL_FAILED_NO_MATCHING_ABIS'), contains('processor'));
    expect(says('INSTALL_FAILED_INSUFFICIENT_STORAGE'), contains('free space'));
    expect(says('INSTALL_FAILED_UPDATE_INCOMPATIBLE'), contains('Uninstall that one first'));
    expect(says('INSTALL_PARSE_FAILED_INCONSISTENT_CERTIFICATES'), contains('Uninstall that one first'));
    expect(says('INSTALL_FAILED_VERSION_DOWNGRADE'), contains('newer version of this app'));
    expect(says('INSTALL_PARSE_FAILED_NOT_APK'), contains('damaged'));
    expect(says('INSTALL_FAILED_SOMETHING_NEW'), "Android didn't install it (INSTALL_FAILED_SOMETHING_NEW).");
    expect(explainAppInstallFailure(''), "Android didn't install it.");
  });
}
