import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/scooter/app_install.dart';
import 'package:opendash_companion/scooter/catalog_bundled.g.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/link_engine.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';

import 'fake_adb.dart';

/// OpenDash Link installed and kept current with OpenDash, like the helper,
/// and its VPN allowed over the cable.
void main() {
  const cert = 'abababababababababababababababababababababababababababababababab';
  const release = Release(
    version: '0.5.0',
    build: 5,
    sha256: 'c0ffee',
    apkUrl: 'https://example.invalid/opendash-link-0.5.0.apk',
    apkName: 'opendash-link-0.5.0.apk',
  );

  /// A scooter with the engine at [installed] (null: none) whose appops
  /// answer [consent] once the grant has been sent.
  FakeAdb scooter({int? installed, bool consent = true, Object? installError}) {
    var granted = false;
    return FakeAdb(
      installError: installError,
      onShell: (cmd) {
        if (cmd == 'dumpsys package $kLinkEnginePackage') {
          return ShellReply(output: installed == null ? 'Unable to find package' : '    versionCode=$installed minSdk=24\n    versionName=0.3.0', exitCode: 0);
        }
        if (cmd == kLinkVpnConsent) {
          granted = true;
          return ShellReply(output: '', exitCode: consent ? 0 : 1);
        }
        if (cmd.startsWith('appops get $kLinkEnginePackage')) {
          return ShellReply(output: granted && consent ? 'ACTIVATE_VPN: allow' : 'ACTIVATE_VPN: default', exitCode: 0);
        }
        return null;
      },
    );
  }

  final fetched = <String>[];
  Future<String> fetch(Release r, Directory dir, void Function(int, int) onProgress) async {
    final path = '${dir.path}/${r.apkName}';
    await File(path).writeAsBytes(const [1, 2, 3]);
    fetched.add(r.apkName);
    onProgress(3, 3);
    return path;
  }

  ApkInfo good() => ApkInfo(packageName: kLinkEnginePackage, versionName: '0.5.0', versionCode: 5, certSha256: [cert]);

  Future<(OpStep, Object?)> runStep(
    FakeAdb adb, {
    ReleaseCheck check = const ReleaseFound(release),
    LinkFetch? fetchWith,
    ApkInfo? Function()? info,
    String sha = 'c0ffee',
  }) async {
    final (step, action) = linkEngineStep(
      adb,
      latest: () async => check,
      fetch: fetchWith ?? fetch,
      inspect: (_) async => (info ?? good)(),
      fileSha256: (_) async => sha,
      cert: cert,
    );
    Object? thrown;
    try {
      await action(step, () {});
    } catch (e) {
      thrown = e;
    }
    return (step, thrown);
  }

  setUp(fetched.clear);

  List<String> installs(FakeAdb adb) => [for (final l in adb.log) if (l.startsWith('install ')) l];

  test('a scooter without it gets it installed and its VPN allowed', () async {
    final adb = scooter();
    final (step, thrown) = await runStep(adb);
    expect(thrown, isNull);
    expect(fetched, ['opendash-link-0.5.0.apk']);
    expect(installs(adb).single, endsWith('opendash-link-0.5.0.apk -r'));
    expect(adb.log, contains(kLinkVpnConsent));
    // The grant comes after the install: there is nothing to allow before.
    expect(adb.log.indexOf(kLinkVpnConsent), greaterThan(adb.log.indexOf(installs(adb).single)));
    expect(step.detail, 'Installed OpenDash Link 0.5.0');
    expect(step.cause, allOf(contains('installed build none'), contains('latest build 5'), contains('installed build 5'), contains('vpn consent allowed')));
  });

  test('an older one is updated', () async {
    final adb = scooter(installed: 3);
    final (step, thrown) = await runStep(adb);
    expect(thrown, isNull);
    expect(installs(adb), hasLength(1));
    expect(step.detail, 'Updated OpenDash Link to 0.5.0');
  });

  test('one that is current is left alone: nothing downloaded, the VPN still allowed', () async {
    for (final installed in [5, 6]) {
      fetched.clear();
      final adb = scooter(installed: installed);
      final (step, thrown) = await runStep(adb);
      expect(thrown, isNull);
      expect(fetched, isEmpty);
      expect(installs(adb), isEmpty);
      expect(adb.log, contains(kLinkVpnConsent));
      expect(step.detail, 'OpenDash Link is up to date');
    }
  });

  test('no release to be found: one already there keeps working, none there is a warning', () async {
    final has = scooter(installed: 3);
    final (_, quiet) = await runStep(has, check: const ReleaseMissing());
    expect(quiet, isNull);
    expect(has.log, contains(kLinkVpnConsent));

    final none = scooter();
    final (step, thrown) = await runStep(none, check: const CheckFailed('offline'));
    expect(thrown, isA<StepWarning>().having((w) => w.message, 'message', kLinkEngineNoRelease));
    expect(installs(none), isEmpty);
    expect(none.log, isNot(contains(kLinkVpnConsent)), reason: 'nothing installed, nothing to allow');
    expect(step.cause, contains('no release found'));
  });

  test('a download that fails is a warning, never an error', () async {
    final adb = scooter(installed: 3);
    final (step, thrown) = await runStep(adb, fetchWith: (_, _, _) async => throw const SocketException('down'));
    expect(thrown, isA<StepWarning>().having((w) => w.message, 'message', kLinkEngineDownloadFailed));
    expect(installs(adb), isEmpty);
    // The one that is there still gets its VPN allowed.
    expect(adb.log, contains(kLinkVpnConsent));
    expect(step.cause, contains('download failed'));
  });

  group('a download that fails its checks is never installed', () {
    for (final (name, info, sha) in <(String, ApkInfo? Function(), String)>[
      ('wrong checksum', good, 'deadbeef'),
      ('another package', () => ApkInfo(packageName: 'com.example.vpn', versionName: 'x', versionCode: 5, certSha256: [cert]), 'c0ffee'),
      ('another signing key', () => ApkInfo(packageName: kLinkEnginePackage, versionName: 'x', versionCode: 5, certSha256: ['ffff']), 'c0ffee'),
      ('not an app at all', () => null, 'c0ffee'),
    ]) {
      test(name, () async {
        final adb = scooter();
        final (step, thrown) = await runStep(adb, info: info, sha: sha);
        expect(thrown, isA<StepWarning>().having((w) => w.message, 'message', kLinkEngineRejected));
        expect(installs(adb), isEmpty);
        expect(step.cause, contains('rejected'));
      });
    }
  });

  test('an install the scooter refuses is a warning', () async {
    final adb = scooter(installError: const InstallFailure('INSTALL_FAILED_INSUFFICIENT_STORAGE'));
    final (step, thrown) = await runStep(adb);
    expect(thrown, isA<StepWarning>().having((w) => w.message, 'message', kLinkEngineInstallFailed));
    expect(step.cause, contains('install failed'));
  });

  test('a VPN that could not be allowed is said, and the install still stands', () async {
    final adb = scooter(consent: false);
    final (step, thrown) = await runStep(adb);
    expect(installs(adb), hasLength(1));
    expect(thrown, isA<StepWarning>().having((w) => w.message, 'message', kLinkEngineNoConsent));
    expect(step.cause, contains('vpn consent not allowed'));
  });

  test('the temporary download is cleaned up', () async {
    late Directory used;
    await runStep(scooter(), fetchWith: (r, dir, p) {
      used = dir;
      return fetch(r, dir, p);
    });
    expect(used.existsSync(), isFalse);
  });

  group('which OpenDash it goes with', () {
    final builtIn = linkPart(const []);

    test('only an OpenDash that can use it: not the stable 0.5, not a build that could not be read', () {
      expect(linkGoesWith(linkOn: true, openDashBuild: kLinkFirstOpenDashBuild, part: builtIn), isTrue);
      expect(linkGoesWith(linkOn: true, openDashBuild: 59983, part: builtIn), isTrue);
      // OpenDash 0.5.0, the stable release: this companion does what 0.5.3 did.
      expect(linkGoesWith(linkOn: true, openDashBuild: 50000, part: builtIn), isFalse);
      expect(linkGoesWith(linkOn: true, openDashBuild: kLinkFirstOpenDashBuild - 1, part: builtIn), isFalse);
      expect(linkGoesWith(linkOn: true, openDashBuild: null, part: builtIn), isFalse);
    });

    test('not with over-the-air updates off, whatever the OpenDash', () {
      expect(linkGoesWith(linkOn: false, openDashBuild: 59983, part: builtIn), isFalse);
    });

    test("the list of apps can say where it comes from, ask for a newer OpenDash, or withdraw it", () {
      CatalogPart listed({String package = kLinkEnginePackage, String signer = cert, int min = 0, bool withdrawn = false}) => CatalogPart(
        id: 'link',
        name: 'OpenDash Link',
        package: package,
        releasesRepo: 'someone/elsewhere',
        releaseFile: 'link-release.json',
        signer: signer,
        minOpenDash: min,
        withdrawn: withdrawn,
      );
      final moved = linkPart([listed()], openDashCert: cert);
      expect(moved.releasesRepo, 'someone/elsewhere');
      // Never below the first OpenDash that can use it, whatever the list says.
      expect(moved.minOpenDash, kLinkFirstOpenDashBuild);
      expect(linkPart([listed(min: 60000)], openDashCert: cert).minOpenDash, 60000);
      final gone = linkPart([listed(withdrawn: true)], openDashCert: cert);
      expect(linkGoesWith(linkOn: true, openDashBuild: 59983, part: gone), isFalse);
    });

    test("an entry for another package, or under another key than OpenDash's, is ignored", () {
      CatalogPart entry({String package = kLinkEnginePackage, String signer = cert}) => CatalogPart(
        id: 'link',
        name: 'OpenDash Link',
        package: package,
        releasesRepo: 'someone/elsewhere',
        releaseFile: 'link-release.json',
        signer: signer,
      );
      expect(linkPart([entry(package: 'com.example.vpn')], openDashCert: cert).releasesRepo, kLinkReleasesRepo);
      expect(linkPart([entry(signer: 'f' * 64)], openDashCert: cert).releasesRepo, kLinkReleasesRepo);
      expect(linkPart(const []).package, kLinkEnginePackage);
    });

    test('the list this build carries names it, and reads', () {
      final listed = parseCatalog(kBundledCatalogJson)!.parts;
      expect(listed.map((p) => p.id), contains('link'));
      // Under OpenDash's release key, so the entry is taken, not ignored.
      final part = linkPart(listed, openDashCert: '25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee');
      expect(part.signer, isNotEmpty);
      expect(part.package, kLinkEnginePackage);
      expect(part.releasesRepo, kLinkReleasesRepo);
      expect(part.minOpenDash, greaterThanOrEqualTo(kLinkFirstOpenDashBuild));
    });
  });

  group('with OpenDash', () {
    test('it is installed after the helper and before OpenDash is stopped', () {
      final adb = FakeAdb();
      final engine = linkEngineStep(adb, latest: () async => const ReleaseMissing(), fetch: fetch, inspect: (_) async => null);
      final ids = [for (final s in installSteps(adb, () => '/x.apk', makeHome: false, linkEngine: engine)) s.$1.id];
      expect(ids.indexOf('link-engine'), ids.indexOf('helper') + 1);
      expect(ids.indexOf('link-engine'), lessThan(ids.indexOf('stop')));
      // A rider with over-the-air updates off gets no such step.
      expect([for (final s in installSteps(adb, () => '/x.apk', makeHome: false)) s.$1.id], isNot(contains('link-engine')));
    });

    test('it is removed with OpenDash, and never offered for removal by itself', () async {
      final adb = FakeAdb(answers: {'pm path $kLinkEnginePackage': 'package:/data/app/link/base.apk', 'pm uninstall $kLinkEnginePackage': 'Success'});
      final (step, action) = linkEngineRemoveStep(adb);
      await action(step, () {});
      expect(adb.log, contains('pm uninstall $kLinkEnginePackage'));

      final gone = FakeAdb();
      final (s2, a2) = linkEngineRemoveStep(gone);
      await a2(s2, () {});
      expect(gone.log, isNot(contains('pm uninstall $kLinkEnginePackage')));

      expect(() => uninstallOtherOps(FakeAdb(), kLinkEnginePackage), throwsArgumentError);
      expect([for (final s in uninstallOps(FakeAdb()).steps) s.id], contains('link-engine'));
    });

    test("it is not one of the rider's own apps", () {
      expect(parseThirdPartyPackages('package:$kLinkEnginePackage\npackage:org.example.maps'), ['org.example.maps']);
      expect(kOtherLink, contains('OpenDash Link'));
    });
  });
}
