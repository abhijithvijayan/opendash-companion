import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/main.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/manual_key_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

const _stock = {'pm path com.olaelectric.hmiclient': 'package:/x.apk'};

Map<String, String> _withOpenDash(String theme) => {
      ..._stock,
      'dumpsys package in.abhijithvijayan.opendash': 'versionCode=2041\nversionName=0.4.0\n',
      'cat $kOpenDashInbox/accepts.json': jsonEncode({
        'v': 1,
        'auto': false,
        'installed': 2041,
        'skipped': 0,
        'usage': {
          'payload': {'theme': theme},
        },
      }),
      'am start': 'Status: ok',
    };

Future<void> _open(WidgetTester t, Adb adb) async {
  final tmp = Directory.systemTemp.createTempSync('companion-theme-test');
  SharedPreferences.setMockInitialValues({'ack_version': kAckVersion});
  final p = Prefs(await SharedPreferences.getInstance());
  await t.pumpWidget(ProviderScope(overrides: [
    prefsProvider.overrideWithValue(p),
    adbProvider.overrideWithValue(adb),
    pauseProvider.overrideWithValue((d) async {}),
    publicKeyProvider.overrideWith((ref) async => 'QAAAAKEY opendash-companion'),
    httpProvider.overrideWithValue(MockClient((_) async => http.Response('', 404))),
    appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/companion.log'))),
    reportsDirProvider.overrideWithValue(Directory('${tmp.path}/reports')),
  ], child: const CompanionApp()));
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextField), '10.1.1.5');
  await t.tap(find.text('Connect'));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

bool _selected(WidgetTester t, String id) => find
    .descendant(of: find.byKey(ValueKey('theme-$id')), matching: find.byIcon(Icons.radio_button_checked_rounded))
    .evaluate()
    .isNotEmpty;

void main() {
  testWidgets('a scooter without OpenDash: Classic chosen, Apex beside it, each with its preview', (t) async {
    await _open(t, FakeAdb(answers: _stock));
    expect(find.text('Dashboard theme'), findsOneWidget);
    expect(find.text('Minimal, the dashboard you know'), findsOneWidget);
    expect(find.text('Bold, segmented, orange; light by day'), findsOneWidget);
    expect(find.byType(Image), findsNWidgets(2));
    expect(_selected(t, 'classic'), isTrue);
    expect(_selected(t, 'apex'), isFalse);
    expect(find.textContaining('OpenDash starts with Classic'), findsOneWidget);
    await _tap(t, find.byKey(const ValueKey('theme-apex')));
    expect(_selected(t, 'apex'), isTrue);
    expect(_selected(t, 'classic'), isFalse);
    expect(find.textContaining('OpenDash starts with Apex'), findsOneWidget);
    expect(find.byKey(const ValueKey('apply-theme')), findsNothing, reason: 'nothing installed to apply it to');
  });

  testWidgets('an installed OpenDash shows its theme, and another can be used now', (t) async {
    final adb = FakeAdb(answers: _withOpenDash('apex'));
    await _open(t, adb);
    await t.scrollUntilVisible(find.byKey(const ValueKey('theme-apex')), 200);
    expect(_selected(t, 'apex'), isTrue);
    expect(find.byKey(const ValueKey('apply-theme')), findsNothing);
    await _tap(t, find.byKey(const ValueKey('theme-classic')));
    expect(find.text('Use Classic now'), findsOneWidget);
    await _tap(t, find.byKey(const ValueKey('apply-theme')));
    await t.tap(find.text('Use Classic'));
    // The payload goes through a real temporary file.
    for (var i = 0; i < 20 && !adb.log.any((c) => c.startsWith('am start')); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    const pending = '$kOpenDashInbox/theme-pending.json';
    expect(jsonDecode(utf8.decode(adb.pushedBytes['$pending.part']!)), {'v': 1, 'theme': 'classic', 'from': 'companion'});
    expect(adb.log, containsAllInOrder(['am force-stop $kOpenDashPackage', 'mv $pending.part $pending', 'am start -S -W -n $kOpenDashActivity']));
  });
}
