import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/flows.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/scooter/apk_signer.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/pm_errors.dart';

import 'fake_adb.dart';

const _remove = 'pm uninstall $kOpenDashPackage';

/// An OpenDash that Android refuses to install over until it is removed.
class _Refusing extends FakeAdb {
  _Refusing() : super(answers: {'am start': 'Status: ok'});
  bool removed = false;

  @override
  Future<ShellReply> shell(String cmd) async {
    if (cmd == _remove) {
      log.add(cmd);
      removed = true;
      return ShellReply(output: 'Success', exitCode: 0);
    }
    return super.shell(cmd);
  }

  @override
  Future<void> install(String apkPath, List<String> options, {void Function(int sent, int total)? onProgress}) async {
    log.add('install $apkPath ${options.join(' ')}');
    if (!removed) throw const InstallFailure('Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: signatures do not match]');
  }
}

void main() {
  final ours = fileSigners('test/fixtures/apps/base.apk')!;
  final theirs = fileSigners('test/fixtures/apps/xxhdpi_b.apk')!;

  group('the decision', () {
    test('keys that differ ask, the same key does not, an unread one leaves it to Android', () {
      expect(replaceDecision(present: true, apk: ours, installed: theirs), ReplaceDecision.ask);
      expect(replaceDecision(present: true, apk: ours, installed: ours), ReplaceDecision.none);
      expect(replaceDecision(present: true, apk: null, installed: theirs), ReplaceDecision.androidDecides);
      expect(replaceDecision(present: true, apk: ours, installed: null), ReplaceDecision.androidDecides);
      expect(replaceDecision(present: true, apk: ours, installed: const []), ReplaceDecision.androidDecides);
      expect(replaceDecision(present: false, apk: ours, installed: theirs), ReplaceDecision.none);
    });

    test('an official release goes by what the status read of the OpenDash there', () {
      expect(replaceDecisionForRelease(present: true, signer: SignerCheck.mismatch), ReplaceDecision.ask);
      expect(replaceDecisionForRelease(present: true, signer: SignerCheck.genuine), ReplaceDecision.none);
      expect(replaceDecisionForRelease(present: true, signer: null), ReplaceDecision.androidDecides);
      expect(replaceDecisionForRelease(present: false, signer: SignerCheck.mismatch), ReplaceDecision.none);
    });
  });

  group('the steps', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp());

    test('OpenDash alone goes first; the home screen and the mode are left alone', () async {
      final adb = FakeAdb(answers: {'am start': 'Status: ok', _remove: 'Success'});
      final op = installOps(adb, '${dir.path}/o.apk', makeHome: true, replace: true);
      final steps = await op.run().last;
      expect(op.failed, isFalse);
      expect(steps.map((s) => s.id).take(5), [kReplaceStepId, 'screensaver', 'helper', 'stop', 'install']);
      expect(steps.first.label, "Remove the OpenDash that's there");
      final log = adb.log;
      expect(log.indexOf(_remove), 0);
      expect(log.indexOf(_remove), lessThan(log.indexWhere((c) => c.startsWith('install '))));
      expect(log, isNot(contains('pm uninstall $kHelperPackage')));
      expect(log.where((c) => c.contains('set-home-activity')), ['cmd package set-home-activity $kOpenDashActivity']);
      expect(log.any((c) => c.startsWith('setScooterMode')), isFalse);
      expect(log.any((c) => c.contains('am start -W -n $kStockActivity')), isFalse);
    });

    test('no replace, no removal', () async {
      final adb = FakeAdb(answers: {'am start': 'Status: ok'});
      final steps = await installOps(adb, '${dir.path}/o.apk', makeHome: false).run().last;
      expect(steps.any((s) => s.id == kReplaceStepId), isFalse);
      expect(adb.log, isNot(contains(_remove)));
    });

    test('a GitHub install removes it only once the download has passed its checks', () async {
      final bytes = List.filled(64, 1);
      final r = Release(version: '0.2.2', build: 2050, sha256: sha256.convert(bytes).toString(), apkUrl: 'https://dl/o.apk', apkName: 'o.apk');
      final adb = FakeAdb(answers: {'am start': 'Status: ok', _remove: 'Success'});
      final op = githubInstallOps(
        adb,
        MockClient((_) async => http.Response.bytes(bytes, 200)),
        r,
        dir,
        inspect: (_) async => ApkInfo(packageName: kOpenDashPackage, versionName: '0.2.2', versionCode: 2050, certSha256: [kOpenDashCertSha256]),
        makeHome: false,
        replace: true,
      );
      final steps = await op.run().last;
      expect(op.failed, isFalse);
      expect(steps.map((s) => s.id).take(4), ['download', 'verify', kReplaceStepId, 'screensaver']);
      expect(replaceOutcome(steps), 'replaced');
    });

    test('a removal that fails stops the install before anything else', () async {
      final adb = FakeAdb(answers: {_remove: 'Failure [DELETE_FAILED_INTERNAL_ERROR]', 'pm path $kOpenDashPackage': 'package:/data/app/x/base.apk'});
      final op = installOps(adb, '${dir.path}/o.apk', makeHome: false, replace: true);
      final steps = await op.run().last;
      expect(steps.first.state, StepState.failed);
      expect(adb.log.any((c) => c.startsWith('install ')), isFalse);
      expect(replaceOutcome(steps), 'failed at $kReplaceStepId');
    });
  });

  group('when the keys could not be read', () {
    test("Android's refusal offers the same install with the removal first", () async {
      final adb = _Refusing();
      final dir = await Directory.systemTemp.createTemp();
      Operation op({required bool replace}) => installOps(
        adb,
        '${dir.path}/o.apk',
        makeHome: false,
        replace: replace,
        replaceRetry: replace ? null : (op: () => op(replace: true), kind: ReplaceKind.official),
      );
      final first = op(replace: false);
      final steps = await first.run().last;
      expect(first.failed, isTrue);
      expect(steps.firstWhere((s) => s.id == 'install').detail, kInstallKeyDiffers);
      expect(failedOnKey(steps), isTrue);
      expect(first.replace?.kind, ReplaceKind.official);

      final again = first.replace!.op();
      expect(again.replace, isNull);
      final after = await again.run().last;
      expect(again.failed, isFalse);
      expect(after.first.id, kReplaceStepId);
      expect(adb.log.indexOf(_remove), lessThan(adb.log.lastIndexWhere((c) => c.startsWith('install '))));
      expect(replaceOutcome(after), 'replaced');
    });

    test('any other failure offers nothing', () {
      final failed = OpStep('install', 'Install OpenDash')
        ..state = StepState.failed
        ..detail = explainInstallFailure('Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]');
      expect(failedOnKey([failed]), isFalse);
    });
  });

  test('the outcome says where it stopped and whether the old one is gone, never a path', () {
    OpStep s(String id, StepState state) => OpStep(id, id)..state = state;
    expect(replaceOutcome([s(kReplaceStepId, StepState.done), s('install', StepState.failed)]), 'failed at install, the old one removed');
    expect(replaceOutcome([s(kReplaceStepId, StepState.cancelled)]), 'cancelled at $kReplaceStepId');
  });

  test("an OpenDash signed by another key has no build to go by", () {
    const fake = ScooterStatus(
      isOlaHeadUnit: true,
      openDashBuild: 999999,
      otherApps: [OtherApp(kOpenDashPackage, '9.9.9', isOpenDash: true, signer: SignerCheck.mismatch)],
    );
    expect(fake.trustedBuild, isNull);
    const official = ScooterStatus(
      isOlaHeadUnit: true,
      openDashBuild: 2041,
      otherApps: [OtherApp(kOpenDashPackage, '0.2.1', isOpenDash: true, signer: SignerCheck.genuine)],
    );
    expect(official.trustedBuild, 2041);
    expect(const ScooterStatus(isOlaHeadUnit: true, openDashBuild: 2041).trustedBuild, 2041, reason: 'an unread key is not held against it');
  });
}
