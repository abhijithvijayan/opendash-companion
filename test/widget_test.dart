import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/ui/about_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/flows.dart' show Inspect;
import 'package:opendash_companion/main.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/ui/update_alerts.dart';
import 'package:opendash_companion/ui/manual_key_screen.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:archive/archive_io.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/report/report.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/ui/actions.dart';
import 'package:opendash_companion/ui/report_actions.dart';
import 'fake_adb.dart';

class _ApkPicker extends FilePicker {
  int calls = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle, String? initialDirectory, FileType type = FileType.any,
    List<String>? allowedExtensions, Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false, int compressionQuality = 0, bool allowMultiple = false,
    bool withData = false, bool withReadStream = false, bool lockParentWindow = false, bool readSequential = false,
  }) async {
    calls++;
    expect(type, FileType.custom);
    expect(allowedExtensions, ['apk']);
    return null;
  }

  @override
  Future<bool?> clearTemporaryFiles() async => true;
}

class _SecondTime extends FakeAdb {
  _SecondTime() : super(answers: {'pm path com.olaelectric.hmiclient': 'package:/x.apk'}) {
    // unreachable → the copy-key ManualKeyScreen (with "Try again"), not the sealed dead-end.
    provisionOutcome = ProvisionOutcome.unreachable;
  }
  int calls = 0;
  @override
  Future<ConnectOutcome> connect(String host) async => ++calls == 1 ? ConnectOutcome.unauthorized : ConnectOutcome.ok;
}

/// Refuses until it has been set up, then is still restarting for one round of tries.
class _TookTheKey extends FakeAdb {
  _TookTheKey() : super(answers: {'pm path com.olaelectric.hmiclient': 'package:/x.apk'});
  int calls = 0;
  @override
  Future<ConnectOutcome> connect(String host) async => ++calls > 10 ? ConnectOutcome.ok : ConnectOutcome.unauthorized;
}

class _Sealed extends FakeAdb {
  ConnectOutcome outcome = ConnectOutcome.unauthorized;
  _Sealed() : super(answers: _withOpenDash) {
    provisionOutcome = ProvisionOutcome.unimplemented;
  }

  @override
  Future<ConnectOutcome> connect(String host) async => outcome;
}

class _KeyApi implements AdbHostApi {
  final selections = <String?>[];

  @override
  Future<bool> hasImportedPrivateKey() async => selections.isNotEmpty && selections.last != null;

  @override
  Future<void> setPrivateKey(String? pem) async => selections.add(pem);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _withOpenDash = {
  'pm path com.olaelectric.hmiclient': 'package:/x.apk',
  'dumpsys package in.abhijithvijayan.opendash': 'versionCode=2041\nversionName=0.2.1\n',
};

class _Flaky extends FakeAdb {
  _Flaky() : super(answers: _withOpenDash);
  bool broken = false;
  ConnectOutcome outcome = ConnectOutcome.ok;
  @override
  Future<ConnectOutcome> connect(String host) async => outcome;
  int disconnects = 0;
  @override
  Future<ShellReply> shell(String cmd) async {
    if (broken) throw const AdbFailure('Lost the connection to the scooter.');
    return super.shell(cmd);
  }

  @override
  Future<void> disconnect() async => disconnects++;
}

MockClient _releases(int build, String version) => MockClient((req) async {
      if (req.url.host == 'api.github.com') {
        return http.Response(
            jsonEncode({
              'body': 'notes',
              'published_at': '2026-11-30T00:00:00Z',
              'assets': [
                {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/j'},
                {'name': 'o.apk', 'browser_download_url': 'https://dl/o.apk'},
              ],
            }),
            200);
      }
      return http.Response(jsonEncode({'version': version, 'build': build, 'apk': 'o.apk', 'sha256': 'ab'}), 200);
    });

Future<void> pumpApp(WidgetTester t,
    {Map<String, Object> prefs = const {},
    Adb? adb,
    http.Client? client,
    AdbHostApi? hostApi,
    Directory? dir,
    Future<bool> Function(Uri)? opener,
    List<String>? alertCalls,
    bool alertsAllowed = true,
    Inspect? inspect,
    List<Override> extra = const []}) async {
  final tmp = dir ?? Directory.systemTemp.createTempSync('companion-test');
  SharedPreferences.setMockInitialValues(prefs);
  final p = Prefs(await SharedPreferences.getInstance());
  await t.pumpWidget(ProviderScope(overrides: [
    prefsProvider.overrideWithValue(p),
    adbProvider.overrideWithValue(adb ?? FakeAdb()),
    pauseProvider.overrideWithValue((d) async {}),
    publicKeyProvider.overrideWith((ref) async => 'QAAAAKEY opendash-companion'),
    httpProvider.overrideWithValue(client ?? MockClient((_) async => http.Response('', 404))),
    appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/companion.log'))),
    reportsDirProvider.overrideWithValue(Directory('${tmp.path}/reports')),
    downloadDirProvider.overrideWithValue(Directory('${tmp.path}/downloads')),
    if (hostApi != null) hostApiProvider.overrideWithValue(hostApi),
    if (inspect != null) inspectProvider.overrideWithValue(inspect),
    if (opener != null) urlOpenerProvider.overrideWithValue(opener),
    alertsPlatformProvider.overrideWithValue((
      allowed: () async => alertsAllowed,
      request: () async {
        alertCalls?.add('request');
        return (granted: true, prompted: true);
      },
      openSettings: () async => true,
      schedule: () async => alertCalls?.add('schedule'),
    )),
    ...extra,
  ], child: const CompanionApp()));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('an arriving update leaves Connect and Scan in place and the channel choice is optional', (t) async {
    final pending = Completer<void>();
    final github = _releases(2050, '0.2.2');
    var checks = 0;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/releases/latest')) {
        checks++;
        await pending.future;
      }
      return github.get(req.url);
    });
    await pumpApp(t, prefs: {
      'ack_version': kAckVersion,
      'recents': jsonEncode([{'host': '10.1.1.5', 'build': 2041}]),
    }, client: client);
    final connect = find.text('Connect');
    final scan = find.byKey(const ValueKey('scan'));
    final before = (t.getCenter(connect), t.getCenter(scan));
    await t.enterText(find.byType(TextField), '10.1.1.6');
    pending.complete();
    await t.pumpAndSettle();
    final after = (t.getCenter(connect), t.getCenter(scan));
    expect(after.$1.dx, before.$1.dx);
    expect(after.$1.dy, closeTo(before.$1.dy, 1));
    expect(after.$2.dx, before.$2.dx);
    expect(after.$2.dy, closeTo(before.$2.dy, 1));
    expect(find.text('10.1.1.6'), findsOneWidget);
    expect(find.text('Beta'), findsNothing);
    for (final state in [
      AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
      AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
    }
    await t.pumpAndSettle();
    expect(checks, 1);

    final channel = find.text('Release channel');
    await t.scrollUntilVisible(channel.hitTestable(), 180, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await t.tap(channel);
    await t.pumpAndSettle();
    final beta = find.text('Beta');
    await t.scrollUntilVisible(beta.hitTestable(), 100, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await t.tap(beta);
    await t.pumpAndSettle();
    expect(t.widget<SegmentedButton<bool>>(find.byKey(const ValueKey('beta-updates'))).selected, {true});
  });

  testWidgets('a first install can choose a local APK while the fallback runs or after both routes fail', (t) async {
    final manifest = Completer<http.Response>();
    final opened = <Uri>[];
    final picker = _ApkPicker();
    FilePicker.platform = picker;
    final client = MockClient((req) async {
      if (req.url.toString() == 'https://github.com/$kOpenDashRepo/releases/latest/download/opendash-release.json') return manifest.future;
      return http.Response('', 403);
    });
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: FakeAdb(answers: {'pm path com.olaelectric.hmiclient': 'package:/x.apk'}),
        client: client, opener: (url) async { opened.add(url); return true; });
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();

    final manual = find.text('Install from a file');
    await t.scrollUntilVisible(manual, 150);
    await t.ensureVisible(manual);
    await t.tap(manual);
    await t.pumpAndSettle();
    await t.tap(find.text('Choose APK'));
    await t.pumpAndSettle();
    expect(picker.calls, 1);
    expect(opened, isEmpty);

    manifest.complete(http.Response('', 503));
    await t.pumpAndSettle();
    await t.ensureVisible(manual);
    expect(find.text("Couldn't find an OpenDash download"), findsOneWidget);
    await t.tap(manual);
    await t.pumpAndSettle();
    expect(find.textContaining('under Assets'), findsOneWidget);
    await t.tap(find.text('Download from GitHub'));
    await t.pumpAndSettle();
    expect(opened.single.toString(), 'https://github.com/$kOpenDashRepo/releases/latest');
    await t.tap(find.text('Choose APK'));
    await t.pumpAndSettle();
    expect(picker.calls, 2);
  });

  testWidgets('a first install found by the fallback can recover from a failed APK transfer', (t) async {
    final picker = _ApkPicker();
    FilePicker.platform = picker;
    final opened = <Uri>[];
    final client = MockClient((req) async {
      if (req.url.host == 'api.github.com') return http.Response('', 403);
      if (req.url.path.endsWith('.apk')) return http.Response('', 503);
      return http.Response(jsonEncode({'version': '0.2.1', 'build': 2041, 'apk': 'opendash.apk', 'sha256': 'af' * 32}), 200);
    });
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: FakeAdb(answers: {'pm path com.olaelectric.hmiclient': 'package:/x.apk'}),
        client: client, opener: (url) async { opened.add(url); return true; });
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    final install = find.text('Install OpenDash 0.2.1');
    expect(install, findsOneWidget);
    expect(find.text("Couldn't find an OpenDash download"), findsNothing);
    final manual = find.text('Install from a file');
    await t.scrollUntilVisible(manual, 150);
    await t.tap(manual);
    await t.pumpAndSettle();
    await t.tap(find.text('Choose APK'));
    await t.pumpAndSettle();
    expect(picker.calls, 1);
    expect(opened, isEmpty);

    await t.scrollUntilVisible(install, -150);
    await t.ensureVisible(install);
    await t.tap(install);
    await t.pumpAndSettle();
    await t.tap(find.text('Install'));
    for (var i = 0; i < 100 && find.text('Done').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Done'), findsOneWidget);
    await t.pumpAndSettle();
    final download = find.text('Download from GitHub');
    await t.scrollUntilVisible(download, 200);
    await t.ensureVisible(download);
    await t.pumpAndSettle();
    await t.tap(download);
    await t.pumpAndSettle();
    expect(opened.single.toString(), 'https://github.com/$kOpenDashRepo/releases/tag/v0.2.1');
    final choose = find.text('Choose APK');
    await t.scrollUntilVisible(choose, 100);
    await t.ensureVisible(choose);
    await t.pumpAndSettle();
    await t.tap(choose);
    await t.pumpAndSettle();
    expect(picker.calls, 2);
    expect(find.byKey(const ValueKey('scooter-header')), findsOneWidget);
  });

  testWidgets('first launch shows the acknowledgement; accepting it opens Connect', (t) async {
    final alerts = <String>[];
    await pumpApp(t, alertCalls: alerts, alertsAllowed: false);
    expect(find.text('Before you start'), findsOneWidget);
    expect(find.text('Connect to your scooter'), findsNothing);
    final button = find.text('I understand');
    await t.scrollUntilVisible(button, 200);
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.text('Connect to your scooter'), findsNothing, reason: 'needs the box ticked first');
    await t.scrollUntilVisible(find.byType(CheckboxListTile), -200);
    await t.tap(find.byType(CheckboxListTile));
    await t.pumpAndSettle();
    expect(find.textContaining('Next, Android asks to allow notifications'), findsOneWidget);
    await t.scrollUntilVisible(button, 200);
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.text('Connect to your scooter'), findsOneWidget);
    expect(alerts, ['request', 'schedule'], reason: 'asked on accepting, so a rider who leaves before installing hears when OpenDash is ready');
  });

  testWidgets('an update with a changed notice asks again, and says it changed', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion - 1});
    expect(find.text('Before you start'), findsOneWidget);
    expect(find.byKey(const ValueKey('ack-changed')), findsOneWidget);
    expect(find.text('Connect to your scooter'), findsNothing);
  });

  testWidgets('first launch does not say the notice changed; it names liability', (t) async {
    await pumpApp(t);
    expect(find.byKey(const ValueKey('ack-changed')), findsNothing);
    expect(find.textContaining('not liable'), findsOneWidget);
  });

  testWidgets('the terms are shown in full and cannot be accepted before the end', (t) async {
    await pumpApp(t);
    // The box comes into view a little before the end of the list.
    await t.scrollUntilVisible(find.text('Read to the end to accept.'), 40);
    expect(t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).onChanged, isNull);
    await t.drag(find.byKey(const ValueKey('ack-list')), const Offset(0, -2000));
    await t.pumpAndSettle();
    expect(t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).onChanged, isNotNull);
    expect(find.text('Read to the end to accept.'), findsNothing);
  });

  testWidgets('an accepted acknowledgement goes straight to Connect', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion});
    expect(find.text('Connect to your scooter'), findsOneWidget);
  });

  testWidgets('the scooter screen has a visible way back to Connect, and About', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: FakeAdb(answers: const {'pm path com.olaelectric.hmiclient': 'package:/x.apk'}));
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scooter-header')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('scooter-about')));
    await t.pumpAndSettle();
    expect(find.byType(AboutScreen), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('status-switch-scooter')));
    await t.pumpAndSettle();
    expect(find.text('Connect to your scooter'), findsOneWidget);
  });

  testWidgets('accepted on the second try: lands on the scooter screen, nothing blank', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: _SecondTime());
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('Set up access'), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scooter-header')), findsOneWidget);
    expect(find.text('Set up access'), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Connect to your scooter'), findsOneWidget);
  });

  // Issue #4: asked for logs, a rider on this screen had no way to send them.
  testWidgets('a scooter that cannot be set up from here still offers Share logs', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: _Sealed(), hostApi: _KeyApi());
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('TRY ANOTHER ADB KEY'), findsOneWidget);
    expect(find.byKey(const ValueKey('sealed-share-logs')), findsOneWidget);
  });

  testWidgets('a refused key leaves the fallback open so the rider can restore the phone key', (t) async {
    final adb = _Sealed();
    final api = _KeyApi();
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, hostApi: api);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('TRY ANOTHER ADB KEY'), findsOneWidget);
    expect(adb.provisionCalls, 1);

    await t.enterText(find.byType(TextField), 'synthetic test input');
    await t.pumpAndSettle();
    final retry = find.text('Save key and try');
    await t.ensureVisible(retry);
    await t.tap(retry);
    await t.pumpAndSettle();
    expect(api.selections, ['synthetic test input']);
    expect(adb.provisionCalls, 1);
    expect(find.textContaining('That key was not accepted'), findsOneWidget);

    final restore = find.text('Use this phone’s generated key');
    await t.ensureVisible(restore);
    await t.tap(restore);
    await t.pumpAndSettle();
    expect(api.selections, ['synthetic test input', null]);
    expect(find.text('Using this phone’s generated key again.'), findsOneWidget);
  });

  testWidgets('an imported key can be restored from About after a successful connection', (t) async {
    final adb = _Sealed();
    final api = _KeyApi();
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, hostApi: api);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    adb.outcome = ConnectOutcome.unreachable;
    await t.enterText(find.byType(TextField), 'test key');
    final retry = find.text('Save key and try');
    await t.ensureVisible(retry);
    await t.pumpAndSettle();
    await t.tap(retry);
    await t.pumpAndSettle();
    expect(find.textContaining('Couldn’t reach the scooter'), findsOneWidget);
    adb.outcome = ConnectOutcome.busy;
    await t.tap(retry);
    await t.pumpAndSettle();
    expect(find.textContaining("isn't answering yet"), findsOneWidget);

    adb.outcome = ConnectOutcome.ok;
    await t.tap(retry);
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Start OpenDash'), 200);
    await t.ensureVisible(find.text('Start OpenDash'));
    expect(find.text('Start OpenDash'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('About'));
    await t.pumpAndSettle();
    final restore = find.text('Use this phone’s generated key');
    await t.scrollUntilVisible(restore, 250);
    await t.tap(restore);
    await t.pumpAndSettle();
    expect(api.selections.last, isNull);
    expect(restore, findsNothing);
  });

  testWidgets('a refused Reconnect opens access setup from the scooter screen', (t) async {
    final adb = _Flaky()..provisionOutcome = ProvisionOutcome.unimplemented;
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    adb.broken = true;
    await t.tap(find.byTooltip('Refresh'));
    await t.pumpAndSettle();
    adb.outcome = ConnectOutcome.unauthorized;
    await t.tap(find.text('Reconnect'));
    await t.pumpAndSettle();
    expect(find.text('TRY ANOTHER ADB KEY'), findsOneWidget);
  });

  testWidgets('Reconnect after a lost connection lands on a working scooter screen', (t) async {
    final adb = _Flaky();
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Start OpenDash'), 200);
    await t.ensureVisible(find.text('Start OpenDash'));
    await t.pumpAndSettle();
    expect(find.text('Start OpenDash'), findsOneWidget);
    adb.broken = true;
    await t.tap(find.byTooltip('Refresh'));
    await t.pumpAndSettle();
    expect(find.text('Lost the connection to the scooter'), findsOneWidget);
    adb.broken = false;
    await t.tap(find.text('Reconnect'));
    await t.pumpAndSettle();
    expect(adb.disconnects, 0);
    await t.scrollUntilVisible(find.text('Start OpenDash'), 200);
    await t.ensureVisible(find.text('Start OpenDash'));
    expect(find.text('Start OpenDash'), findsOneWidget);
  });

  testWidgets('a skipped version can still be installed from the actions', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion, 'skipped_opendash': 2050}, adb: FakeAdb(answers: _withOpenDash), client: _releases(2050, '0.2.2'));
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('OpenDash 0.2.2 is out'), findsNothing);
    await t.scrollUntilVisible(find.text('Update to 0.2.2'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Update to 0.2.2'), findsOneWidget);
  });

  testWidgets('an OpenDash that is installed while the stock dashboard is still home can be made the home screen', (t) async {
    final adb = FakeAdb(answers: {..._withOpenDash, 'cmd package set-home-activity': 'Success', 'am start': 'Status: ok'});
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    final button = find.byKey(const ValueKey('make-home'));
    await t.scrollUntilVisible(button, 200);
    expect(button, findsOneWidget);
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    final note = find.text('OpenDash is installed, but the stock dashboard still comes up when the scooter starts.');
    expect(note, findsOneWidget);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pumpAndSettle();
    await t.tap(find.text('Make it home'));
    await t.pumpAndSettle();
    expect(adb.log, containsAllInOrder([
      'cmd package set-home-activity in.abhijithvijayan.opendash/.MainActivity',
      'am start -a android.intent.action.MAIN -c android.intent.category.HOME',
    ]));
  });

  testWidgets('not offered when OpenDash is the home screen already', (t) async {
    final adb = FakeAdb(answers: {..._withOpenDash, 'cmd package resolve-activity': 'priority=0\nin.abhijithvijayan.opendash/.MainActivity\n'});
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Install from a file'), 200);
    expect(find.byKey(const ValueKey('make-home')), findsNothing);
  });

  testWidgets('a scooter that took the key but is not in yet is never shown as one that cannot be set up', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: _TookTheKey());
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.textContaining("can't be set up from here"), findsNothing);
    expect(find.text('Set up access'), findsNothing);
    expect(find.text("10.1.1.5 isn't ready yet"), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scooter-header')), findsOneWidget);
  });

  testWidgets('a scooter still starting is shown as not ready, not as lost and not as "not an Ola head unit"', (t) async {
    var up = false;
    final adb = FakeAdb(
      answers: _withOpenDash,
      onShell: (cmd) => !up && cmd.startsWith('pm path') ? ShellReply(output: "cmd: Can't find service: package", exitCode: 20) : null,
    );
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text("This isn't an Ola head unit"), findsNothing);
    expect(find.text('Lost the connection to the scooter'), findsNothing);
    expect(find.text("The scooter isn't ready yet"), findsOneWidget);
    up = true;
    await t.tap(find.text('Reconnect'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Start OpenDash'), 200);
    await t.ensureVisible(find.text('Start OpenDash'));
    expect(find.text('Start OpenDash'), findsOneWidget);
  });

  testWidgets('Restart OpenDash is offered only when OpenDash is installed', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: FakeAdb(answers: _withOpenDash));
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Restart OpenDash'), 200);
    expect(find.text('Restart OpenDash'), findsOneWidget);
  });

  testWidgets('Restart OpenDash is absent when OpenDash is not installed', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion});
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scooter-header')), findsOneWidget);
    expect(find.text('Restart OpenDash'), findsNothing);
  });

  testWidgets('Send to scooter is offered when OpenDash takes updates from the phone', (t) async {
    final adb = FakeAdb(answers: {
      ..._withOpenDash,
      'cat /sdcard/Android/data/in.abhijithvijayan.opendash/files/companion/accepts.json': '{"v":1,"auto":false,"installed":2041,"skipped":0}',
    });
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, client: _releases(2050, '0.2.2'));
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Send to scooter'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Send to scooter'), findsOneWidget);
  });

  testWidgets('an update already sent says so instead of offering to send again', (t) async {
    final adb = FakeAdb(answers: {
      ..._withOpenDash,
      'cat /sdcard/Android/data/in.abhijithvijayan.opendash/files/companion/accepts.json': '{"v":1,"auto":false,"installed":2041,"skipped":0}',
      'cat /sdcard/Android/data/in.abhijithvijayan.opendash/files/companion/incoming/opendash-release.json': '{"build":2050}',
    });
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, client: _releases(2050, '0.2.2'));
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.text('OpenDash 0.2.2 is waiting on the dashboard'), findsOneWidget);
    expect(find.text('Send to scooter'), findsNothing);
    expect(find.text('OpenDash 0.2.2 is out'), findsNothing, reason: 'one card for one update');
  });
  testWidgets('Share logs asks which logs, then zips the chosen ones and opens the share sheet', (t) async {
    final dir = Directory.systemTemp.createTempSync('companion-test');
    final share = _Share();
    final adb = FakeAdb(answers: {
      ..._withOpenDash,
      'ls -ln $kOpenDashLogDir': '-rw-rw---- 1 1 1 22271 2026-11-25 17:33 opendash.jsonl\n'
          '-rw-rw---- 1 1 1 5000000 2026-11-25 17:33 raw-1.jsonl\n'
          '-rw-rw---- 1 1 1 540 2026-11-25 17:33 bus-1.jsonl\n',
      'ls -ln ${projectionLogDir('openplay')}': '-rw-rw---- 1 1 1 700 2026-12-24 17:33 openplay.jsonl\n',
    })
      ..files['${projectionLogDir('openplay')}/openplay.jsonl'] = '{"evt":"start"}'
      ..files['$kOpenDashLogDir/opendash.jsonl'] = '{"e":"boot"}'
      ..files['$kOpenDashLogDir/bus-1.jsonl'] = '{"f":1}'
      ..files['$kOpenDashLogDir/raw-1.jsonl'] = '{"f":2}';
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, hostApi: share, dir: dir);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const ValueKey('share-logs')), 200);
    await t.ensureVisible(find.byKey(const ValueKey('share-logs')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('share-logs')));
    await t.pumpAndSettle();

    // The chooser: this app's and OpenDash's logs ticked, the CAN recordings not.
    expect(find.text('Which logs?'), findsOneWidget);
    expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('log-companion'))).value, isTrue);
    expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('log-openDash'))).value, isTrue);
    expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('log-canBus'))).value, isFalse);
    expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('log-projection'))).value, isTrue);
    expect(find.textContaining('4.8 MB'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('log-canBus')));
    await t.tap(find.byKey(const ValueKey('log-companion')));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('log-share')));
    await _untilShared(t, share);
    expect(share.shared, isNotNull);
    final names = ZipDecoder().decodeBytes(File(share.shared!).readAsBytesSync()).files.map((f) => f.name).toList();
    expect(names, unorderedEquals(['summary.txt', 'opendash/opendash.jsonl', 'openplay/openplay.jsonl', 'can/bus-1.jsonl', 'can/raw-1.jsonl']));
    expect(find.textContaining('Collecting logs'), findsNothing);
  });

  testWidgets("Share logs without OpenDash on the scooter shares this app's log straight away", (t) async {
    final dir = Directory.systemTemp.createTempSync('companion-test');
    final share = _Share();
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: FakeAdb(answers: {'pm path com.olaelectric.hmiclient': 'package:/x.apk'}), hostApi: share, dir: dir);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const ValueKey('share-logs')), 200);
    await t.ensureVisible(find.byKey(const ValueKey('share-logs')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('share-logs')));
    await _untilShared(t, share);
    expect(find.text('Which logs?'), findsNothing);
    final names = ZipDecoder().decodeBytes(File(share.shared!).readAsBytesSync()).files.map((f) => f.name).toList();
    expect(names, unorderedEquals(['companion.log', 'summary.txt']));
  });

  testWidgets("Share logs from the home page works before any connection, with this app's log", (t) async {
    final dir = Directory.systemTemp.createTempSync('companion-test');
    final share = _Share();
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, hostApi: share, dir: dir);
    final link = find.byKey(const ValueKey('home-share-logs'));
    await t.scrollUntilVisible(link, 200, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    expect(find.text('Having trouble? Share logs'), findsOneWidget);
    await t.tap(link);
    await _untilShared(t, share);
    final names = ZipDecoder().decodeBytes(File(share.shared!).readAsBytesSync()).files.map((f) => f.name).toList();
    expect(names, unorderedEquals(['companion.log', 'summary.txt']));
  });

  testWidgets('a failed connection offers Share logs on the card that says so', (t) async {
    final share = _Share();
    final adb = _Sealed()..outcome = ConnectOutcome.unreachable;
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, hostApi: share);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    final button = find.byKey(const ValueKey('connect-share-logs'));
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await _untilShared(t, share);
    expect(share.shared, isNotNull);
  });

  group('Clear scooter logs', () {
    const listing = '-rw-rw---- 1 1 1 22271 2026-11-25 17:33 opendash.jsonl\n'
        '-rw-rw---- 1 1 1 540 2026-11-25 17:33 bus-1.jsonl\n'
        '-rw-rw---- 1 1 1 300 2026-11-25 17:33 burst-1.jsonl\n'
        '-rw-rw---- 1 1 1 5000000 2026-11-25 17:33 raw-1.jsonl\n'
        '-rw-rw---- 1 1 1 5000000 2026-11-25 17:33 raw-2.jsonl\n';

    Future<void> open(WidgetTester t, FakeAdb adb) async {
      await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb);
      await t.enterText(find.byType(TextField), '10.1.1.5');
      await t.tap(find.text('Connect'));
      await t.pumpAndSettle();
      final clear = find.byKey(const ValueKey('clear-scooter-logs'));
      await t.scrollUntilVisible(clear, 200);
      await t.ensureVisible(clear);
      await t.pumpAndSettle();
      await t.tap(clear);
      await t.pumpAndSettle();
    }

    testWidgets('confirms per kind, keeps raw recordings, and restarts a running OpenDash', (t) async {
      final adb = FakeAdb(answers: {..._withOpenDash, 'ls -ln $kOpenDashLogDir': listing, 'pidof $kOpenDashPackage': '4242'});
      await open(t, adb);
      expect(find.text('Clear logs from the scooter?'), findsOneWidget);
      expect(find.textContaining('This deletes 1 OpenDash log file, 2 CAN bus recordings (23 KB).'), findsOneWidget);
      expect(find.textContaining('Park and lock the scooter first.'), findsOneWidget);
      expect(find.text('Also delete raw recordings (2)'), findsOneWidget);
      expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('clear-raw-recordings'))).value, isFalse);
      await t.tap(find.byKey(const ValueKey('confirm-clear-scooter-logs')));
      await t.pumpAndSettle();
      final stop = adb.log.indexOf('am force-stop $kOpenDashPackage');
      final remove = adb.log.indexWhere((c) => c.startsWith('rm -f '));
      final start = adb.log.indexOf('am start -S -W -n $kOpenDashActivity');
      expect(stop, greaterThanOrEqualTo(0));
      expect(remove, greaterThan(stop));
      expect(adb.log[remove], contains('opendash.jsonl'));
      expect(adb.log[remove], contains('bus-1.jsonl'));
      expect(adb.log[remove], isNot(contains('raw-')));
      expect(start, greaterThan(remove));
      expect(find.text('Clear logs from the scooter?'), findsNothing);
      expect(find.text('Cleared 3 scooter log files. OpenDash restarted.'), findsOneWidget);
    });

    testWidgets('deletes raw recordings only once the rider ticks them', (t) async {
      final adb = FakeAdb(answers: {..._withOpenDash, 'ls -ln $kOpenDashLogDir': listing, 'pidof $kOpenDashPackage': '4242'});
      await open(t, adb);
      await t.tap(find.byKey(const ValueKey('clear-raw-recordings')));
      await t.pumpAndSettle();
      expect(find.textContaining('This deletes 1 OpenDash log file, 2 CAN bus recordings, 2 raw recordings (9.6 MB).'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('confirm-clear-scooter-logs')));
      await t.pumpAndSettle();
      final remove = adb.log.singleWhere((c) => c.startsWith('rm -f '));
      expect(remove, contains('raw-1.jsonl'));
      expect(remove, contains('raw-2.jsonl'));
    });

    testWidgets('leaves an OpenDash that is not running alone, and offers no raw option when there are none', (t) async {
      final adb = FakeAdb(answers: {..._withOpenDash, 'ls -ln $kOpenDashLogDir': '-rw-rw---- 1 1 1 22271 2026-11-25 17:33 opendash.jsonl\n'});
      await open(t, adb);
      expect(find.byKey(const ValueKey('clear-raw-recordings')), findsNothing);
      await t.tap(find.byKey(const ValueKey('confirm-clear-scooter-logs')));
      await t.pumpAndSettle();
      expect(adb.log.where((c) => c.startsWith('rm -f ')), hasLength(1));
      expect(adb.log.where((c) => c.startsWith('am ')), isEmpty);
      expect(find.text('Cleared 1 scooter log file.'), findsOneWidget);
    });

    testWidgets('with only raw recordings there, nothing can be cleared until they are ticked', (t) async {
      final adb = FakeAdb(answers: {..._withOpenDash, 'ls -ln $kOpenDashLogDir': '-rw-rw---- 1 1 1 5000 2026-11-25 17:33 raw-1.jsonl\n'});
      await open(t, adb);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('confirm-clear-scooter-logs'))).onPressed, isNull);
      await t.tap(find.byKey(const ValueKey('clear-raw-recordings')));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('confirm-clear-scooter-logs'))).onPressed, isNotNull);
    });
  });

  testWidgets('Report a problem opens a filled-in issue on the repository the rider picks', (t) async {
    final opened = <Uri>[];
    await pumpApp(
      t,
      prefs: {'ack_version': kAckVersion},
      adb: FakeAdb(answers: _withOpenDash),
      opener: (u) async {
        opened.add(u);
        return true;
      },
    );
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const ValueKey('report-problem')), 200);
    await t.ensureVisible(find.byKey(const ValueKey('report-problem')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('report-problem')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('report-opendash')));
    await t.pumpAndSettle();
    final u = opened.single;
    expect(u.toString(), startsWith('https://github.com/abhijithvijayan/opendash/issues/new?body='));
    expect(u.queryParameters['body'], contains('OpenDash: 0.2.1 (build 2041)'));
  });
}

/// Frames for the dialogs, real time for the file work, until the share sheet opens.
Future<void> _untilShared(WidgetTester t, _Share share) async {
  for (var i = 0; i < 100 && share.shared == null; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.pumpAndSettle();
}

class _Share extends AdbHostApi {
  String? shared;
  @override
  Future<void> shareFile(String path, String mimeType, String subject) async => shared = path;
}
