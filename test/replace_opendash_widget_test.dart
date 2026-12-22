import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/ui/actions.dart';
import 'package:opendash_companion/ui/update_notices.dart';

import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

const _odPath = '/data/app/od/base.apk';
const _remove = 'pm uninstall $kOpenDashPackage';
final _apk = List.filled(64, 3);
final _sha = sha256.convert(_apk).toString();

MockClient _github() => MockClient((req) async {
      final u = req.url.toString();
      if (u.startsWith('https://api.github.com/')) {
        return http.Response(
            jsonEncode({
              'body': 'n',
              'assets': [
                {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/j'},
                {'name': 'o.apk', 'browser_download_url': 'https://dl/o.apk'},
              ],
            }),
            200);
      }
      if (u == 'https://dl/j') return http.Response(jsonEncode({'version': '0.2.2', 'build': 2050, 'apk': 'o.apk', 'sha256': _sha}), 200);
      return http.Response.bytes(_apk, 200);
    });

/// A scooter with an OpenDash at build 2041, signed by the key of
/// [installed] (null: its key can't be read). [refuse]: Android won't
/// install over it until it is removed.
class _Scooter extends FakeAdb {
  _Scooter({this.installed, this.refuse = false, this.label});
  final List<int>? installed;

  /// What the OpenDash there calls itself in its manifest.
  final String? label;
  final bool refuse;
  bool removed = false;

  @override
  Future<ShellReply> shell(String cmd) async {
    if (cmd == _remove) {
      log.add(cmd);
      removed = true;
      return ShellReply(output: 'Success', exitCode: 0);
    }
    final there = !removed;
    final read = there && installed != null ? installedApkReply(cmd, _odPath, installed!) : null;
    if (read != null) return read;
    final answer = switch (cmd) {
      'pm path com.olaelectric.hmiclient' => 'package:/x.apk',
      'pm path $kOpenDashPackage' => there && installed != null ? 'package:$_odPath' : '',
      'pm list packages -3' => there ? 'package:$kOpenDashPackage\n' : '',
      'dumpsys package $kOpenDashPackage' => there ? 'versionCode=2041\nversionName=0.2.1\n' : '',
      _ when cmd.startsWith('cmd package query-activities') && cmd.endsWith('-p $kOpenDashPackage') =>
        there ? '      ApplicationInfo:\n        labelRes=0x0 nonLocalizedLabel=${label ?? 'null'} icon=0x7f0c0000 banner=0x0\n' : '',
      _ when cmd.startsWith('am start') => 'Status: ok',
      _ => null,
    };
    if (answer != null) {
      log.add(cmd);
      return ShellReply(output: answer, exitCode: 0);
    }
    return super.shell(cmd);
  }

  @override
  Future<void> install(String apkPath, List<String> options, {void Function(int sent, int total)? onProgress}) async {
    log.add('install $apkPath ${options.join(' ')}');
    if (refuse && !removed) throw const InstallFailure('Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: signatures do not match]');
    onProgress?.call(10, 10);
  }
}

class _Picker extends FilePicker {
  _Picker(this.path);
  final String path;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle, String? initialDirectory, FileType type = FileType.any,
    List<String>? allowedExtensions, Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false, int compressionQuality = 0, bool allowMultiple = false,
    bool withData = false, bool withReadStream = false, bool lockParentWindow = false, bool readSequential = false,
  }) async =>
      FilePickerResult([PlatformFile(path: path, name: 'o.apk', size: File(path).lengthSync())]);

  @override
  Future<bool?> clearTemporaryFiles() async => true;
}

ApkInfo _info(String cert) => ApkInfo(packageName: kOpenDashPackage, versionName: '0.2.2', versionCode: 2050, certSha256: [cert]);

Future<void> _connect(WidgetTester t) async {
  await t.enterText(find.byType(TextField), '10.1.1.5');
  await t.tap(find.text('Connect'));
  await t.pumpAndSettle();
}

Future<void> _until(WidgetTester t, Finder f) async {
  for (var i = 0; i < 100 && f.evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.pumpAndSettle();
}

Future<void> _untilDone(WidgetTester t) async {
  for (var i = 0; i < 200 && find.text('Done').evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 100));
  }
  expect(find.text('Done'), findsOneWidget);
}

/// Closes the progress screen: the app keeps whether one is up across tests.
Future<void> _close(WidgetTester t) async {
  await t.pumpAndSettle();
  await t.tap(find.text('Done'));
  await t.pumpAndSettle();
}

String _log(Directory dir) => File('${dir.path}/companion.log').readAsStringSync();

void main() {
  final theirs = File('test/fixtures/apps/xxhdpi_b.apk').readAsBytesSync();
  final ours = File('test/fixtures/apps/base.apk').readAsBytesSync();
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('replace-od'));

  testWidgets('an OpenDash signed by another key: no update cards, and Install official OpenDash replaces it', (t) async {
    final adb = _Scooter(installed: theirs);
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, client: _github(), dir: dir, inspect: (_) async => _info(kOpenDashCertSha256));
    await _connect(t);

    expect(find.byKey(const ValueKey('opendash-unofficial')), findsOneWidget);
    expect(find.byType(OpenDashUpdateNotice), findsNothing, reason: 'its build 2041 says nothing about 0.2.2');
    expect(find.text('Update to 0.2.2'), findsNothing);
    expect(find.text('Reinstall 0.2.2'), findsNothing);
    expect(find.text('Remove OpenDash'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('install-official')));
    await t.pumpAndSettle();
    expect(find.text(kReplaceTitle), findsOneWidget);
    expect(find.textContaining(replaceBody(ReplaceKind.official)), findsOneWidget);
    expect(find.text('Install OpenDash 0.2.2?'), findsNothing, reason: 'asked once');
    await t.tap(find.text('Replace'));
    await _untilDone(t);

    expect(find.text("Remove the OpenDash that's there"), findsOneWidget);
    final log = adb.log;
    expect(log.indexOf(_remove), greaterThanOrEqualTo(0));
    expect(log.indexOf(_remove), lessThan(log.indexWhere((c) => c.startsWith('install '))));
    expect(log.any((c) => c.contains('set-home-activity $kStockActivity')), isFalse);
    expect(log.any((c) => c.startsWith('setScooterMode')), isFalse);
    expect(_log(dir), contains('replace OpenDash: replaced'));
    expect(_log(dir), isNot(contains('o.apk')));
    await _close(t);
  });

  testWidgets('Cancel removes nothing', (t) async {
    final adb = _Scooter(installed: theirs);
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, client: _github(), dir: dir);
    await _connect(t);
    await t.tap(find.byKey(const ValueKey('install-official')));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(adb.log, isNot(contains(_remove)));
    expect(_log(dir), contains('replace OpenDash: declined'));
  });

  testWidgets('with no release known, Install official OpenDash is off and says why', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: _Scooter(installed: theirs));
    await _connect(t);
    final button = t.widget<FilledButton>(find.byKey(const ValueKey('install-official')));
    expect(button.onPressed, isNull);
    expect(find.textContaining("Couldn't find the latest release to install."), findsOneWidget);
  });

  testWidgets('an official OpenDash shows its update card and no red card', (t) async {
    // Its key can't be read: nothing is held against it.
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: _Scooter(), client: _github());
    await _connect(t);
    expect(find.byKey(const ValueKey('opendash-unofficial')), findsNothing);
    expect(find.byType(OpenDashUpdateNotice), findsOneWidget);
  });

  testWidgets("keys that can't be read: Android refuses, and the failure screen offers Replace", (t) async {
    final adb = _Scooter(refuse: true);
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, client: _github(), dir: dir, inspect: (_) async => _info(kOpenDashCertSha256));
    await _connect(t);
    await t.tap(find.text('Install now'));
    await t.pumpAndSettle();
    expect(find.text('Update to OpenDash 0.2.2?'), findsOneWidget, reason: 'no key to compare: the usual question');
    await t.tap(find.text('Update'));
    await _untilDone(t);

    expect(find.textContaining('signed by a different key'), findsOneWidget);
    expect(find.textContaining('Uninstall it first'), findsNothing);
    expect(adb.log, isNot(contains(_remove)));
    final replace = find.byKey(const ValueKey('replace-opendash'));
    final progressScroll = find.descendant(
      of: find.byKey(const ValueKey('progress-list')),
      matching: find.byType(Scrollable),
    ).first;
    await t.scrollUntilVisible(replace, 160, scrollable: progressScroll);
    await t.pumpAndSettle();
    expect(replace, findsOneWidget);
    await t.tap(replace);
    await t.pumpAndSettle();
    expect(find.text(kReplaceTitle), findsOneWidget);
    expect(find.textContaining(replaceBody(ReplaceKind.official)), findsOneWidget);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Replace')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await _untilDone(t);

    expect(find.text("That didn't finish"), findsNothing);
    final log = adb.log;
    expect(log.indexOf(_remove), lessThan(log.lastIndexWhere((c) => c.startsWith('install '))));
    expect(find.byKey(const ValueKey('replace-opendash')), findsNothing);
    expect(_log(dir), contains('replace OpenDash: replaced'));
    await _close(t);
  });

  testWidgets("the rider's own build over someone else's copy: asked once more, then it replaces", (t) async {
    final picked = '${dir.path}/picked.apk';
    File(picked).writeAsBytesSync(theirs);
    FilePicker.platform = _Picker(picked);
    final adb = _Scooter(installed: ours);
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, dir: dir, inspect: (_) async => _info('ff'));
    await _connect(t);
    final manual = find.text('Install from a file');
    await t.scrollUntilVisible(manual.hitTestable(), 150, scrollable: find.byType(Scrollable).first);
    await t.tap(manual);
    await t.pumpAndSettle();
    await t.tap(find.text('Choose APK'));
    await _until(t, find.text('Not an official build'));
    expect(find.text('Not an official build'), findsOneWidget);
    await t.tap(find.text('Install anyway'));
    await _until(t, find.text(kReplaceTitle));
    expect(find.text(kReplaceTitle), findsOneWidget);
    expect(find.textContaining(replaceBody(ReplaceKind.yours)), findsOneWidget);
    expect(find.text('Install this OpenDash build?'), findsNothing);
    await t.tap(find.text('Replace'));
    await _untilDone(t);
    expect(adb.log.indexOf(_remove), lessThan(adb.log.indexWhere((c) => c.startsWith('install '))));
    await _close(t);
  });

  testWidgets('the same key asks nothing more', (t) async {
    final picked = '${dir.path}/picked.apk';
    File(picked).writeAsBytesSync(ours);
    FilePicker.platform = _Picker(picked);
    final adb = _Scooter(installed: ours);
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, dir: dir, inspect: (_) async => _info('ff'));
    await _connect(t);
    final manual = find.text('Install from a file');
    await t.scrollUntilVisible(manual.hitTestable(), 150, scrollable: find.byType(Scrollable).first);
    await t.tap(manual);
    await t.pumpAndSettle();
    await t.tap(find.text('Choose APK'));
    await _until(t, find.text('Install anyway'));
    await t.tap(find.text('Install anyway'));
    await _until(t, find.text('Install this OpenDash build?'));
    expect(find.text(kReplaceTitle), findsNothing);
    expect(find.text('Install this OpenDash build?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(adb.log, isNot(contains(_remove)));
  });

  testWidgets('a clone under OpenDash\'s package is named for what it is', (t) async {
    final adb = _Scooter(installed: theirs, label: 'RITDASH HMI');
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, client: _github(), dir: dir, inspect: (_) async => _info(kOpenDashCertSha256));
    await _connect(t);

    expect(find.text('"RITDASH HMI" is in OpenDash\'s place'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('install-official')));
    await t.pumpAndSettle();
    expect(find.textContaining(replaceBody(ReplaceKind.official, name: 'RITDASH HMI')), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
  });

  test('the app name is read only when Android has it as text', () {
    expect(parseAppLabel('labelRes=0x0 nonLocalizedLabel=RITDASH HMI icon=0x7f0c0000 banner=0x0'), 'RITDASH HMI');
    expect(parseAppLabel('labelRes=0x7f11005e nonLocalizedLabel=null icon=0x7f07008b banner=0x0'), isNull);
    expect(parseAppLabel(''), isNull);
    const od = OtherApp(kOpenDashPackage, '1', isOpenDash: true, signer: SignerCheck.mismatch, label: 'OpenDash');
    expect(const ScooterStatus(isOlaHeadUnit: true, otherApps: [od]).foreignOpenDashName, isNull, reason: 'a rebuild that kept the name');
    const genuine = OtherApp(kOpenDashPackage, '1', isOpenDash: true, signer: SignerCheck.genuine, label: 'RITDASH HMI');
    expect(const ScooterStatus(isOlaHeadUnit: true, otherApps: [genuine]).foreignOpenDashName, isNull);
  });

  test('the red card is shown for a copy signed by another key only', () {
    expect(
      const ScooterStatus(isOlaHeadUnit: true, openDashBuild: 1, otherApps: [OtherApp(kOpenDashPackage, '1', isOpenDash: true, signer: SignerCheck.mismatch)])
          .openDashSigner,
      SignerCheck.mismatch,
    );
  });
}
