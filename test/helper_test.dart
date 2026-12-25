import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/apk_signer.dart';
import 'package:opendash_companion/scooter/helper.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/pm_errors.dart';
import 'package:opendash_companion/scooter/theme_handoff.dart';

import 'fake_adb.dart';

const _broadcast = 'am broadcast -a in.abhijithvijayan.opendash.helper.UPDATING -n in.abhijithvijayan.opendash.helper/.UpdateReceiver --es phase';
const _service = 'in.abhijithvijayan.opendash.helper/in.abhijithvijayan.opendash.helper.HelperService';
const _get = 'settings get secure enabled_accessibility_services';
final _helperBytes = List.generate(300, (i) => i % 251);

/// Keeps the helper APK as it was handed to the installer: the file is gone after.
class _Adb extends FakeAdb {
  _Adb({super.onShell, this.helperError, super.installError});

  final Object? helperError;
  List<int>? helperInstalled;

  @override
  Future<void> install(String apkPath, List<String> options, {void Function(int sent, int total)? onProgress}) async {
    if (apkPath.endsWith('/helper.apk')) {
      log.add('install helper.apk ${options.join(' ')}');
      if (helperError != null) throw helperError!;
      helperInstalled = File(apkPath).readAsBytesSync();
      return;
    }
    await super.install(apkPath, options, onProgress: onProgress);
  }
}

/// A Settings.Secure that answers what was last put.
ShellReply? Function(String) _settings(String initial, {bool keep = true}) {
  var value = initial;
  return (cmd) {
    if (cmd == _get) return ShellReply(output: '$value\n', exitCode: 0);
    final put = RegExp(r"^settings put secure enabled_accessibility_services '(.*)'$").firstMatch(cmd);
    if (put != null && keep) value = put.group(1)!;
    if (cmd == 'settings delete secure enabled_accessibility_services' && keep) value = 'null';
    if (cmd.startsWith('am start')) return ShellReply(output: 'Status: ok', exitCode: 0);
    if (cmd.startsWith('pm path $kHelperPackage')) return ShellReply(output: 'package:/data/app/h/base.apk', exitCode: 0);
    if (cmd.startsWith('pm uninstall')) return ShellReply(output: 'Success', exitCode: 0);
    return null;
  };
}

/// The scooter's shell reading an installed APK the way [installedSigners]
/// does (`tail -c` / `head -c`, base64), from a file on this machine.
ShellReply? _installedApk(String cmd, List<int> bytes) {
  if (!cmd.contains('/data/app/h/base.apk') || !cmd.endsWith('| base64')) return null;
  List<int> out = bytes;
  final tail = RegExp(r'tail -c (\+?)(\d+)').firstMatch(cmd)!;
  final n = int.parse(tail.group(2)!);
  out = tail.group(1) == '+' ? out.sublist(n - 1) : out.sublist(out.length - n < 0 ? 0 : out.length - n);
  final head = RegExp(r'head -c (\d+)').firstMatch(cmd);
  if (head != null) out = out.sublist(0, int.parse(head.group(1)!).clamp(0, out.length));
  return ShellReply(output: base64.encode(out), exitCode: 0);
}

void main() {
  late Directory dir;
  late String withHelper;
  late String withoutHelper;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp();
    withHelper = '${dir.path}/with.apk';
    withoutHelper = '${dir.path}/without.apk';
    File(withHelper).writeAsBytesSync(ZipEncoder().encodeBytes(Archive()
      ..addFile(ArchiveFile.string('AndroidManifest.xml', 'm'))
      ..addFile(ArchiveFile.bytes(kHelperAsset, _helperBytes))));
    File(withoutHelper).writeAsBytesSync(ZipEncoder().encodeBytes(Archive()..addFile(ArchiveFile.string('AndroidManifest.xml', 'm'))));
  });
  tearDown(() => dir.delete(recursive: true));

  group('the accessibility list', () {
    test('the helper is added after what is there, never in its place', () {
      expect(withHelperService(''), _service);
      expect(withHelperService('null\n'), _service);
      expect(withHelperService('com.a/.A:com.b/.B\n'), 'com.a/.A:com.b/.B:$_service');
      expect(withHelperService('com.a/.A:$_service'), isNull);
      expect(withHelperService('in.abhijithvijayan.opendash.helper/.HelperService'), isNull);
    });

    test('only the helper is taken off it', () {
      expect(withoutHelperService('com.a/.A:$_service:com.b/.B'), 'com.a/.A:com.b/.B');
      expect(withoutHelperService(_service), '');
      expect(withoutHelperService('com.a/.A'), isNull);
      expect(withoutHelperService('null'), isNull);
      expect(withoutHelperService('in.abhijithvijayan.opendash/.Other'), isNull);
    });
  });

  group('an install', () {
    test('installs the helper from the APK and switches it on before OpenDash is stopped, then tells it of the update', () async {
      final adb = _Adb(onShell: _settings('com.a/.A'));
      final steps = await installOps(adb, withHelper, makeHome: false).run().last;
      expect(adb.helperInstalled, _helperBytes);
      final log = adb.log;
      expect(log.sublist(log.indexOf('install helper.apk -r'), log.indexOf('am force-stop $kOpenDashPackage')).where((c) => !c.contains('$kOpenDashPackage.UPDATING')), [
        'install helper.apk -r',
        _get,
        "settings put secure enabled_accessibility_services 'com.a/.A:$_service'",
        'settings put secure accessibility_enabled 1',
        _get,
        '$_broadcast start --el expect_ms 180000',
      ]);
      expect(log.indexOf('$_broadcast done'), log.indexWhere((c) => c.startsWith('install ${dir.path}')) + 1);
      expect(log.where((c) => c.startsWith(_broadcast)), hasLength(2));
      expect(steps.every((s) => s.state == StepState.done), isTrue);
    });

    group('a helper signed by someone else', () {
      final ours = File('test/fixtures/apps/base.apk').readAsBytesSync();
      final theirs = File('test/fixtures/apps/xxhdpi_b.apk').readAsBytesSync();

      String opendashCarrying(List<int> helper) {
        final path = '${dir.path}/carrying.apk';
        File(path).writeAsBytesSync(ZipEncoder().encodeBytes(Archive()
          ..addFile(ArchiveFile.string('AndroidManifest.xml', 'm'))
          ..addFile(ArchiveFile.bytes(kHelperAsset, helper))));
        return path;
      }

      test('the fixtures are signed by different keys', () {
        final a = fileSigners('test/fixtures/apps/base.apk'), b = fileSigners('test/fixtures/apps/xxhdpi_b.apk');
        expect(a, isNotNull);
        expect(b, isNotNull);
        expect(a!.any(b!.contains), isFalse);
      });

      test('is uninstalled first, so the one inside this OpenDash can take its place', () async {
        final settings = _settings('com.a/.A');
        final adb = _Adb(onShell: (cmd) => _installedApk(cmd, theirs) ?? settings(cmd));
        await installOps(adb, opendashCarrying(ours), makeHome: false).run().last;
        final log = adb.log;
        expect(log.indexOf('pm uninstall $kHelperPackage'), greaterThanOrEqualTo(0));
        expect(log.indexOf('pm uninstall $kHelperPackage'), lessThan(log.indexOf('install helper.apk -r')));
      });

      const dupe = InstallFailure(
        'Failure [INSTALL_FAILED_DUPLICATE_PERMISSION: Package in.abhijithvijayan.opendash attempting to redeclare '
        'permission in.abhijithvijayan.opendash.permission.HELPER already owned by in.abhijithvijayan.opendash.helper]',
      );

      // An OpenDash that carries no helper leaves a clone's helper in place,
      // and Android then refuses OpenDash beside it (emulator, 2026-12-22).
      test('that blocks OpenDash is removed, and OpenDash installed again', () async {
        final settings = _settings('');
        final adb = FakeAdb(installError: dupe, installFailures: 1, onShell: (cmd) => _installedApk(cmd, theirs) ?? settings(cmd));
        final steps = await installOps(adb, 'test/fixtures/apps/base.apk', makeHome: false).run().last;
        final install = steps.firstWhere((s) => s.id == 'install');
        expect(install.state, StepState.done);
        expect(install.detail, kForeignHelperRemoved);
        expect(adb.log.where((c) => c == 'pm uninstall $kHelperPackage'), hasLength(1));
        expect(adb.log.where((c) => c.startsWith('install test/fixtures/apps/base.apk')), hasLength(2));
      });

      test("OpenDash's own helper is never removed for it, and the failure says why", () async {
        final settings = _settings('');
        final adb = FakeAdb(installError: dupe, onShell: (cmd) => _installedApk(cmd, ours) ?? settings(cmd));
        final steps = await installOps(adb, 'test/fixtures/apps/base.apk', makeHome: false).run().last;
        final install = steps.firstWhere((s) => s.id == 'install');
        expect(install.state, StepState.failed);
        expect(install.detail, kForeignHelperBlocks);
        expect(adb.log, isNot(contains('pm uninstall $kHelperPackage')));
      });

      test('one signed by the same key is updated in place', () async {
        final settings = _settings('com.a/.A');
        final adb = _Adb(onShell: (cmd) => _installedApk(cmd, ours) ?? settings(cmd));
        await installOps(adb, opendashCarrying(ours), makeHome: false).run().last;
        expect(adb.log, isNot(contains('pm uninstall $kHelperPackage')));
        expect(adb.log, contains('install helper.apk -r'));
      });
    });

    test('a helper already on the list is not added again', () async {
      final adb = _Adb(onShell: _settings(_service));
      final steps = await installOps(adb, withHelper, makeHome: false).run().last;
      expect(adb.log.where((c) => c.startsWith('settings put secure enabled_accessibility_services')), isEmpty);
      expect(adb.log, contains('settings put secure accessibility_enabled 1'));
      expect(steps.firstWhere((s) => s.id == 'helper').state, StepState.done);
    });

    test('an APK that carries no helper skips the step with a note', () async {
      final adb = _Adb(onShell: _settings(''));
      final steps = await installOps(adb, withoutHelper, makeHome: false).run().last;
      final helper = steps.firstWhere((s) => s.id == 'helper');
      expect(helper.state, StepState.done);
      expect(helper.detail, kHelperNotBundled);
      expect(adb.helperInstalled, isNull);
      expect(adb.log.any((c) => c.contains('accessibility')), isFalse);
    });

    test('a helper that will not install is a warning, and OpenDash is still installed', () async {
      final adb = _Adb(onShell: _settings(''), helperError: const InstallFailure('Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]'));
      final steps = await installOps(adb, withHelper, makeHome: false).run().last;
      final helper = steps.firstWhere((s) => s.id == 'helper');
      expect(helper.state, StepState.warning);
      expect(helper.detail, kHelperInstallFailed);
      expect(adb.log.any((c) => c.startsWith('settings put secure enabled')), isFalse);
      expect(steps.firstWhere((s) => s.id == 'install').state, StepState.done);
      expect(steps.firstWhere((s) => s.id == 'launch').state, StepState.done);
    });

    test('a service Android drops once as the update finishes is put back', () async {
      final keeps = _settings(''), drops = _settings('', keep: false);
      var puts = 0;
      final adb = _Adb(onShell: (cmd) {
        if (cmd.startsWith('settings put secure enabled')) puts++;
        return puts < 2 ? drops(cmd) : keeps(cmd);
      });
      final steps = await installOps(adb, withHelper, makeHome: false).run().last;
      expect(puts, 2);
      expect(steps.firstWhere((s) => s.id == 'helper').state, StepState.done);
    });

    test('a service that does not stay on the list is a warning, and the install goes on', () async {
      final adb = _Adb(onShell: _settings('', keep: false));
      final steps = await installOps(adb, withHelper, makeHome: false).run().last;
      final helper = steps.firstWhere((s) => s.id == 'helper');
      expect(helper.state, StepState.warning);
      expect(helper.detail, kHelperNotOn);
      expect(steps.firstWhere((s) => s.id == 'launch').state, StepState.done);
    });

    test('a failed OpenDash install tells the helper so, and never that it is done', () async {
      final adb = _Adb(onShell: _settings(''), installError: const InstallFailure('Failure [INSTALL_FAILED_INVALID_APK]'));
      await installOps(adb, withHelper, makeHome: false).run().last;
      expect(adb.log, contains('$_broadcast failed'));
      expect(adb.log, isNot(contains('$_broadcast done')));
    });

    test('a broadcast nobody takes changes nothing', () async {
      final settings = _settings('');
      final adb = _Adb(onShell: (cmd) => cmd.startsWith('am broadcast') ? ShellReply(output: 'Error: no receiver', exitCode: 255) : settings(cmd));
      final steps = await installOps(adb, withoutHelper, makeHome: false).run().last;
      expect(steps.every((s) => s.state == StepState.done), isTrue);
    });
  });

  group('removing OpenDash', () {
    test('takes only the helper off the list and uninstalls it, before OpenDash', () async {
      final adb = _Adb(onShell: _settings('com.a/.A:$_service'));
      final steps = await uninstallOps(adb).run().last;
      expect(adb.log.sublist(2), [
        _get,
        "settings put secure enabled_accessibility_services 'com.a/.A'",
        'pm path $kHelperPackage',
        'pm uninstall $kHelperPackage',
        // OpenDash's other part, the link engine: not on this scooter.
        'pm path $kLinkEnginePackage',
        'pm uninstall $kOpenDashPackage',
      ]);
      expect(steps.every((s) => s.state == StepState.done), isTrue);
    });

    test('a list with only the helper on it is cleared', () async {
      final adb = _Adb(onShell: _settings(_service));
      await uninstallOps(adb).run().last;
      expect(adb.log, contains('settings delete secure enabled_accessibility_services'));
    });

    test('a helper that will not uninstall is a warning, and OpenDash is still removed', () async {
      final settings = _settings('');
      final adb = _Adb(onShell: (cmd) => cmd == 'pm uninstall $kHelperPackage' ? ShellReply(output: 'Failure [DELETE_FAILED_INTERNAL_ERROR]', exitCode: 0) : settings(cmd));
      final steps = await uninstallOps(adb).run().last;
      expect(steps.firstWhere((s) => s.id == 'helper').state, StepState.warning);
      expect(steps.firstWhere((s) => s.id == 'uninstall').state, StepState.done);
    });
  });

  test('nothing the app does to OpenDash stops the helper', () async {
    final adb = _Adb(onShell: _settings(_service));
    await installOps(adb, withHelper, makeHome: true).run().last;
    await launchOps(adb, viaHome: true).run().last;
    await themeOps(adb, 'apex', viaHome: true).run().last;
    await uninstallOps(adb).run().last;
    final stops = adb.log.where((c) => c.contains('force-stop')).toList();
    expect(stops, isNotEmpty);
    expect(stops.every((c) => c == 'am force-stop $kOpenDashPackage'), isTrue);
  });
}
