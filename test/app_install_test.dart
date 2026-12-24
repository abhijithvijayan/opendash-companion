import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/app_file.dart';
import 'package:opendash_companion/scooter/app_install.dart';
import 'package:opendash_companion/scooter/catalog_bundled.g.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/pm_errors.dart';

import 'apk_signer_test.dart' show fakeApk, toybox;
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

    test('a copy from someone else on the scooter: refused before anything is sent', () {
      final v = decide([piece(_pkg)], scooter: const ScooterCopy(installed: true, versionCode: 3, signers: [kSignerB]));
      expect((kindOf(v), (v as Refuse).message), (Refusal.differentCopy, differentCopyMessage('Example')));
      expect(decide([piece(_pkg)], scooter: const ScooterCopy(installed: true, versionCode: 3, signers: [kSignerA])), isA<InstallApp>());
      expect(decide([piece(_pkg)], scooter: const ScooterCopy(installed: true, versionCode: 3)), isA<InstallApp>(),
          reason: "signers that couldn't be read leave it to Android");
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

    // A rider brought Link from a file and was refused (2026-12-22): one
    // OpenDash signed installs like any app; another copy is refused.
    test("OpenDash Link from a file: OpenDash's own installs, any other copy is refused", () {
      final ours = decide([piece(kLinkEnginePackage, signers: [kOpenDashCertSha256])], base: info(kLinkEnginePackage, certs: [kOpenDashCertSha256]));
      expect(ours, isA<InstallApp>());
      final older = decide([piece(kLinkEnginePackage, signers: [kOpenDashCertSha256])],
          base: info(kLinkEnginePackage, certs: [kOpenDashCertSha256], versionCode: 3),
          scooter: const ScooterCopy(installed: true, versionCode: 9, versionName: '0.1.9', signers: [kOpenDashCertSha256]));
      expect(older, isA<ConfirmDowngrade>());
      final theirs = decide([piece(kLinkEnginePackage)]);
      expect((kindOf(theirs), (theirs as Refuse).message), (Refusal.openDash, kOtherLink));
      expect(kLinkInstalled, isNot(contains('Apps')));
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
      expect((kindOf(byName), (byName as Refuse).message), (Refusal.flagged, "F is on OpenDash's list of unsafe apps.\n\nNot safe."));
      expect(kindOf(decide([piece(_pkg)], base: info(_pkg, certs: [kSignerB]), flagged: [flag])), Refusal.flagged);
      expect(kindOf(decide([piece(_pkg, signers: [kSignerA, kSignerB])], flagged: [flag])), Refusal.flagged);
    });
  });

  group('flagged message', () {
    String msg(String reason) => flaggedMessage({'name': 'F', 'reason': reason});
    test('only a closing sentence that starts "Remove it" is left off', () {
      expect(msg('Bad. Remove it unless you rely on it.'), "F is on OpenDash's list of unsafe apps.\n\nBad.");
      expect(msg('Bad! Remove it'), "F is on OpenDash's list of unsafe apps.\n\nBad!");
      expect(msg('Remove it now. It is bad.'), "F is on OpenDash's list of unsafe apps.\n\nRemove it now. It is bad.");
      expect(msg('Do not Remove it lightly.'), "F is on OpenDash's list of unsafe apps.\n\nDo not Remove it lightly.");
      expect(msg('Remove it.'), "F is on OpenDash's list of unsafe apps.");
    });
  });

  test('refusal titles: the file, or the app', () {
    for (final k in [Refusal.notAnApp, Refusal.unreadable, Refusal.noBase, Refusal.mismatched]) {
      expect(refusalTitle(k), "Can't install this file", reason: k.name);
    }
    for (final k in [Refusal.flagged, Refusal.openDash, Refusal.scooterSoftware, Refusal.differentCopy]) {
      expect(refusalTitle(k), "Can't install this app", reason: k.name);
    }
  });

  group('the bundled catalogue', () {
    final flagged = parseCatalog(kBundledCatalogJson)!.flagged;
    final entry = flagged.firstWhere((f) => (f['packagePrefixes'] as List?)?.isNotEmpty ?? false);
    final prefix = (entry['packagePrefixes'] as List).first as String;
    final signers = [for (final s in entry['signers'] as List) s as String];

    test('Waze is ride-allowed but not recommended by the catalogue', () {
      final waze = parseCatalog(kBundledCatalogJson)!.apps.singleWhere((app) => app['id'] == 'waze');
      expect((waze['package'], waze['usableWhileRiding'], waze['recommended']), ('com.waze', true, false));
    });

    test('has a flagged entry with a package prefix and signers to test', () {
      expect(signers, hasLength(greaterThanOrEqualTo(2)));
      expect(prefix, isNotEmpty);
    });

    test('an app under its package prefix is refused: on the list, why, and no "Remove it" for an app not yet there', () {
      final v = decideAppInstall(pieces: [piece('${prefix}home')], base: info('${prefix}home', certs: const []), flagged: flagged);
      expect(kindOf(v), Refusal.flagged);
      final message = (v as Refuse).message;
      final reason = entry['reason'] as String;
      expect(reason, contains('Remove it'), reason: 'the bundled reason is written for an installed app');
      expect(message, startsWith("${entry['name']} is on OpenDash's list of unsafe apps.\n\n"));
      expect(message, endsWith(reason.substring(0, reason.indexOf('Remove it')).trim()));
      expect(message, isNot(contains('Remove it')));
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

    test("the installed copy's signer, from its APK", () async {
      final apk = fakeApk([1, 2, 3]);
      final adb = FakeAdb(answers: {'pm path $_pkg': 'package:/data/app/$_pkg-1/base.apk\n'}, onShell: (c) => toybox(c, apk));
      final c = await readScooterCopy(adb, _pkg);
      expect(c.signers, hasLength(1));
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

    test('an older version the scooter refuses: remove it first', () async {
      final adb = FakeAdb(installError: const InstallFailure('Failure [INSTALL_FAILED_VERSION_DOWNGRADE]'));
      final op = appInstallOps(adb, ['/x/base.apk'], downgrade: true, doneNote: '');
      await op.run().last;
      expect(adb.log, ['install /x/base.apk -r -d']);
      expect(op.steps.single.detail, startsWith("The scooter won't go back to an older version"));
    });

    test('names no app in what the log keeps', () {
      final op = appInstallOps(FakeAdb(), ['/x/base.apk'], downgrade: false, doneNote: 'Installed Example.');
      expect(op.title, isNot(contains('Example')));
      expect(op.steps.map((s) => s.label).join(), isNot(contains('Example')));
      expect(describeAppInstall(package: _pkg, versionCode: 7, pieces: 3, outcome: 'refused (${Refusal.flagged.name})'),
          'install an app: $_pkg versionCode 7 3 pieces refused (flagged)');
      expect(describeAppInstall(outcome: 'refused (notAnApp)'), 'install an app: refused (notAnApp)');
      expect(describeAppInstall(package: _pkg, pieces: 5, sent: 3, outcome: 'installed'), 'install an app: $_pkg 3 of 5 pieces installed');
      expect(describeAppInstall(package: _pkg, pieces: 2, sent: 2, outcome: 'installed'), 'install an app: $_pkg 2 pieces installed');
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
    expect(explainAppInstallFailure('Failure [INSTALL_FAILED_VERSION_DOWNGRADE]', downgrade: true),
        "The scooter won't go back to an older version of this app. Remove it under On your scooter in Apps first, then install the older one.");
    expect(says('INSTALL_PARSE_FAILED_NOT_APK'), contains('damaged'));
    expect(says('INSTALL_FAILED_SOMETHING_NEW'), "Android didn't install it (INSTALL_FAILED_SOMETHING_NEW).");
    expect(explainAppInstallFailure(''), "Android didn't install it.");
  });
}
