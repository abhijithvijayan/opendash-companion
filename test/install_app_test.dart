import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opendash_companion/ui/install_app.dart';

import 'app_file_test.dart' show kSignerA;
import 'app_grants_test.dart' show dumpsys;
import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

final _info = ApkInfo(
  packageName: 'com.example.app',
  versionName: '1.0',
  versionCode: 7,
  certSha256: [kSignerA],
  label: 'Example Notes',
  signerName: 'Test Signer A',
);

class _Picker extends FilePicker {
  _Picker(this.path);
  final String path;
  int cleared = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle, String? initialDirectory, FileType type = FileType.any,
    List<String>? allowedExtensions, Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false, int compressionQuality = 0, bool allowMultiple = false,
    bool withData = false, bool withReadStream = false, bool lockParentWindow = false, bool readSequential = false,
  }) async {
    expect(type, FileType.any, reason: 'what the file is comes from what is in it');
    return FilePickerResult([PlatformFile(path: path, name: path.split('/').last, size: File(path).lengthSync())]);
  }

  @override
  Future<bool?> clearTemporaryFiles() async {
    cleared++;
    return true;
  }
}

Future<void> _sheet(WidgetTester t, Widget sheet) async {
  await t.pumpWidget(MaterialApp(home: Scaffold(body: sheet)));
}

void main() {
  group('sheets', () {
    testWidgets('the confirmation: name, package, version, signer, one line, Install or Cancel', (t) async {
      await _sheet(t, AppInstallSheet(info: _info));
      expect(find.text('Example Notes'), findsOneWidget);
      expect(find.text('com.​example.​app'), findsOneWidget);
      expect(find.text('Version 1.0'), findsOneWidget);
      expect(find.text('Signed by Test Signer A'), findsOneWidget);
      expect(find.text("Not from the OpenDash Store: OpenDash hasn't checked this app."), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Install'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Cancel'), findsOneWidget);
      expect(find.textContaining('game data'), findsNothing);
      expect(find.byKey(const ValueKey('on-scooter')), findsNothing);
      expect(find.byType(Text), findsNWidgets(7), reason: 'nothing else');
    });

    testWidgets('no common name: the start of the certificate fingerprint; game data noted', (t) async {
      final info = ApkInfo(packageName: 'com.example.app', versionName: '', versionCode: 7, certSha256: const [kSignerA]);
      await _sheet(t, AppInstallSheet(info: info, obb: true));
      expect(find.text('Signed by A2:5A:ED:52:78:E6:47:6A'), findsOneWidget);
      expect(find.text('Version 7'), findsOneWidget);
      expect(find.text('com.example.app'), findsOneWidget, reason: 'the package stands in for a missing name');
      expect(find.text('The game data in this file is left out.'), findsOneWidget);
    });

    testWidgets('an app the scooter has: its version there, one line', (t) async {
      await _sheet(t, AppInstallSheet(info: _info, onScooter: '0.9'));
      expect(find.text('On the scooter: 0.9'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Install'), findsOneWidget);
    });

    testWidgets('an older version: said up front, and the button says so', (t) async {
      await _sheet(t, AppInstallSheet(info: _info, onScooter: '2.0', older: true));
      expect(find.text('This is older than the version on the scooter (2.0).'), findsOneWidget);
      expect(find.text('On the scooter: 2.0'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Install older version'), findsOneWidget);
    });

    testWidgets("a file that isn't an app: titled as the file", (t) async {
      await _sheet(t, const AppRefusedSheet(title: "Can't install this file", message: 'Not an app.'));
      expect(find.text("Can't install this file"), findsOneWidget);
    });

    testWidgets('a refusal: the reason and OK, no Install', (t) async {
      await _sheet(t, const AppRefusedSheet(message: 'Not safe.'));
      expect(find.text("Can't install this app"), findsOneWidget);
      expect(find.text('Not safe.'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);
      expect(find.text('Install'), findsNothing);
    });
  });

  group('from the Apps tab', () {
    late Directory dir;
    late String apk;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('install-app-test');
      apk = '${dir.path}/picked.apk';
      File('test/fixtures/apps/base.apk').copySync(apk);
    });
    tearDown(() {
      dir.deleteSync(recursive: true);
      CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync());
    });

    Future<FakeAdb> open(WidgetTester t, {FakeAdb? with_}) async {
      final adb = with_ ?? FakeAdb(answers: {'pm path com.olaelectric.hmiclient': 'package:/x.apk'});
      await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb, dir: dir, inspect: (_) async => _info);
      await t.enterText(find.byType(TextField), '10.1.1.5');
      await t.tap(find.text('Connect'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tab-apps')));
      await t.pumpAndSettle();
      final button = find.byKey(const ValueKey('apps-from-file'));
      await t.scrollUntilVisible(button, 200);
      expect(t.widget<ButtonStyleButton>(button).onPressed, isNotNull);
      return adb;
    }

    Future<void> tapAndRead(WidgetTester t) async {
      await t.runAsync(() async {
        await t.tap(find.byKey(const ValueKey('apps-from-file')));
        for (var i = 0; i < 20 && find.byType(BottomSheet).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await t.pump();
        }
      });
      await t.pumpAndSettle();
    }

    testWidgets('installs it, says where it is, and logs no name or file', (t) async {
      final picker = _Picker(apk);
      FilePicker.platform = picker;
      final adb = await open(t);
      await tapAndRead(t);
      expect(find.text('Signed by Test Signer A'), findsOneWidget);
      await t.runAsync(() async {
        await t.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Install')));
        for (var i = 0; i < 20 && find.byKey(const ValueKey('done-note')).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await t.pump();
        }
      });
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('done-note')));
      await t.pumpAndSettle();
      expect(adb.log.where((c) => c.startsWith('install ')).single, matches(RegExp(r'^install \S+/picked -r$')),
          reason: "Android reads a neutral name, not the rider's file");
      expect(File(apk).existsSync(), isFalse, reason: 'moved, not copied');
      expect(find.text("Installed Example Notes. It's in Apps on the scooter."), findsOneWidget);
      expect(picker.cleared, greaterThan(0));
      final log = File('${dir.path}/companion.log').readAsStringSync();
      expect(log, contains('install an app: com.example.app versionCode 7 1 piece installed'));
      expect(log, isNot(contains('Example Notes')));
      expect(log, isNot(contains('picked.apk')));
      final listed = find.byKey(const ValueKey('other-app-com.example.app'));
      expect(t.any(listed), isFalse, reason: 'the fake scooter lists nothing; the name is kept for when it does');
      final prefs = Prefs(await SharedPreferences.getInstance());
      expect(prefs.installedLabels, {'com.example.app': 'Example Notes'});
    });

    testWidgets('after the install, what the app asks for is offered, and only what is left ticked is allowed', (t) async {
      FilePicker.platform = _Picker(apk);
      final granted = <String>{};
      await open(t, with_: FakeAdb(answers: {'pm path com.olaelectric.hmiclient': 'package:/x.apk'}, onShell: (cmd) {
        final m = RegExp(r'^pm grant com\.example\.app android\.permission\.(\w+)$').firstMatch(cmd);
        if (m != null) granted.add(m.group(1)!);
        if (cmd == 'dumpsys package com.example.app') return ShellReply(output: dumpsys(granted: granted), exitCode: 0);
        return null;
      }));
      await tapAndRead(t);
      await t.runAsync(() async {
        await t.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Install')));
        for (var i = 0; i < 40 && find.byType(CheckboxListTile).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await t.pump();
        }
      });
      await t.pumpAndSettle();
      expect(find.text('Allow what Example Notes asks for?'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNWidgets(3));
      await t.tap(find.byKey(const ValueKey('grant-Microphone')));
      await t.tap(find.byKey(const ValueKey('grant-Notifications')));
      await t.pump();
      await t.runAsync(() async {
        await t.tap(find.text('Allow'));
        for (var i = 0; i < 40 && find.byType(SnackBar).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await t.pump();
        }
      });
      await t.pump();
      expect(granted, {'ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION'});
      expect(find.text('Allowed Location.'), findsOneWidget);
      final log = File('${dir.path}/companion.log').readAsStringSync();
      expect(log, contains('permissions: Location, Microphone, Notifications offered; allowed Location'));
      expect(log, isNot(contains('Example Notes')));
    });

    testWidgets('Not now allows nothing', (t) async {
      FilePicker.platform = _Picker(apk);
      final adb = await open(t, with_: FakeAdb(answers: {
        'pm path com.olaelectric.hmiclient': 'package:/x.apk',
        'dumpsys package com.example.app': dumpsys(),
      }));
      await tapAndRead(t);
      await t.runAsync(() async {
        await t.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Install')));
        for (var i = 0; i < 40 && find.byType(CheckboxListTile).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await t.pump();
        }
      });
      await t.pumpAndSettle();
      await t.runAsync(() async {
        await t.tap(find.text('Not now'));
        await t.pumpAndSettle();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      expect(adb.log.where((c) => c.startsWith('pm grant')), isEmpty);
      expect(File('${dir.path}/companion.log').readAsStringSync(), contains('offered, not now'));
    });

    testWidgets('an app this phone installed is listed by its name, with its package', (t) async {
      await pumpApp(t,
          prefs: {'ack_version': kAckVersion, 'installed_labels': jsonEncode({'com.example.app': 'Example Notes'})},
          adb: FakeAdb(answers: {
            'pm path com.olaelectric.hmiclient': 'package:/x.apk',
            'pm list packages -3': 'package:com.example.app\npackage:org.example.other\n',
            'dumpsys package': '    versionName=1.0\n',
          }),
          dir: dir);
      await t.enterText(find.byType(TextField), '10.1.1.5');
      await t.tap(find.text('Connect'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tab-apps')));
      await t.pumpAndSettle();
      final tile = find.byKey(const ValueKey('other-app-com.example.app'));
      await t.scrollUntilVisible(tile, 200);
      expect(find.descendant(of: tile, matching: find.text('Example Notes')), findsOneWidget);
      expect(find.descendant(of: tile, matching: find.text('com.example.app · 1.0')), findsOneWidget);
      expect(find.text('org.\u200Bexample.\u200Bother'), findsOneWidget, reason: 'others keep their package name');
    });

    testWidgets('a flagged app: the reason, and no Install', (t) async {
      final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
      CompanionCatalog.useBundledForTest(jsonEncode({
        ...doc,
        'flagged': [
          {'id': 'f', 'name': 'F', 'reason': 'Switches the scooter to service mode.', 'signers': [kSignerA]},
        ],
      }));
      FilePicker.platform = _Picker(apk);
      final adb = await open(t);
      await tapAndRead(t);
      expect(find.text("Can't install this app"), findsOneWidget);
      expect(find.text("F is on OpenDash's list of unsafe apps.\n\nSwitches the scooter to service mode."), findsOneWidget);
      expect(find.descendant(of: find.byType(BottomSheet), matching: find.text('Install')), findsNothing);
      expect(adb.log.where((c) => c.startsWith('install')), isEmpty);
      expect(File('${dir.path}/companion.log').readAsStringSync(), contains('refused (flagged)'));
    });
  });
}
