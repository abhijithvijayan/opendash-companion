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

const _list = 'https://api.github.com/repos/$kOpenDashRepo/releases?per_page=5';
const _latest = 'https://api.github.com/repos/$kOpenDashRepo/releases/latest';

Map<String, String> _scooter({bool? beta, int build = 40000}) => {
      'pm path com.olaelectric.hmiclient': 'package:/x.apk',
      'dumpsys package in.abhijithvijayan.opendash': 'versionCode=$build\nversionName=0.4.0\n',
      'cat $kOpenDashInbox/accepts.json': jsonEncode({
        'v': 1,
        'auto': false,
        'installed': build,
        'skipped': 0,
        'beta': ?beta,
      }),
      'am start': 'Status: ok',
    };

Map<String, Object?> _gh(String version, {bool pre = false}) => {
      'tag_name': 'v$version',
      'prerelease': pre,
      'body': 'n',
      'assets': [
        {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/$version.json'},
        {'name': 'o-$version.apk', 'browser_download_url': 'https://dl/o-$version.apk'},
      ],
    };

MockClient _github(List<String> seen) => MockClient((req) async {
      final u = req.url.toString();
      seen.add(u);
      if (u == _latest) return http.Response(jsonEncode(_gh('0.4.1')), 200);
      if (u == _list) return http.Response(jsonEncode([_gh('0.5.0-beta.1', pre: true), _gh('0.4.1')]), 200);
      final m = RegExp(r'^https://dl/(.+)\.json$').firstMatch(u);
      if (m != null) {
        final v = m.group(1)!;
        return http.Response(jsonEncode({'version': v, 'build': v == '0.4.1' ? 40100 : 49951, 'apk': 'o-$v.apk', 'sha256': 'ab'}), 200);
      }
      return http.Response('', 404);
    });

Future<Prefs> _open(WidgetTester t, Adb adb, List<String> seen, {bool? pick, MockClient? github}) async {
  final tmp = Directory.systemTemp.createTempSync('companion-beta-test');
  SharedPreferences.setMockInitialValues({'ack_version': kAckVersion, 'beta_updates': ?pick});
  final p = Prefs(await SharedPreferences.getInstance());
  await t.pumpWidget(ProviderScope(overrides: [
    prefsProvider.overrideWithValue(p),
    adbProvider.overrideWithValue(adb),
    pauseProvider.overrideWithValue((d) async {}),
    publicKeyProvider.overrideWith((ref) async => 'QAAAAKEY opendash-companion'),
    httpProvider.overrideWithValue(github ?? _github(seen)),
    appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/companion.log'))),
    reportsDirProvider.overrideWithValue(Directory('${tmp.path}/reports')),
  ], child: const CompanionApp()));
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextField), '10.1.1.5');
  await t.tap(find.text('Connect'));
  await t.pumpAndSettle();
  return p;
}

final _switch = find.byKey(const ValueKey('beta-updates'));

bool _on(WidgetTester t) => t.widget<SegmentedButton<bool>>(_switch).selected.single;

Finder _segment(String label) => find.descendant(of: _switch, matching: find.text(label));

void main() {
  testWidgets('off by default: the newest full release is offered; on, the newest of all, and it is remembered', (t) async {
    final seen = <String>[];
    final p = await _open(t, FakeAdb(answers: _scooter()), seen);
    expect(find.text('OpenDash 0.4.1 is out'), findsOneWidget);
    await t.scrollUntilVisible(_switch, 200, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(_segment('Beta'));
    await t.pumpAndSettle();
    expect(_on(t), isFalse);
    expect(find.text('Release channel'), findsOneWidget);
    expect(find.text('This scooter is on Stable.'), findsOneWidget);
    expect(find.textContaining('also picks the updates for this app'), findsOneWidget);
    expect(seen, isNot(contains(_list)));
    await t.tap(_segment('Beta'));
    await t.pumpAndSettle();
    expect(_on(t), isTrue);
    expect(p.betaUpdates, isTrue);
    expect(seen, contains(_list));
    expect(find.text('This scooter is on Stable.'), findsOneWidget, reason: 'what the scooter is on, not the pick');
    expect(find.textContaining('The scooter switches to Beta'), findsOneWidget);
    await t.tap(_segment('Stable'));
    await t.pumpAndSettle();
    expect(_on(t), isFalse);
    expect(p.betaUpdates, isFalse);
    expect(find.textContaining('The scooter switches'), findsNothing);
    await t.tap(_segment('Beta'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('OpenDash 0.5.0-beta.1 is out'), -200, scrollable: find.byType(Scrollable).first);
    expect(find.text('OpenDash 0.5.0-beta.1 is out'), findsOneWidget);

    // A skip by mistake has a way back; Later puts the banner away for now.
    final banner = find.byKey(const ValueKey('opendash-update'), skipOffstage: false);
    Future<void> press(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await press(find.text('Skip this version', skipOffstage: false));
    expect(banner, findsNothing);
    expect(find.text('You skipped OpenDash 0.5.0-beta.1.', skipOffstage: false), findsOneWidget);
    await press(find.text('Show it again', skipOffstage: false));
    expect(banner, findsOneWidget);
    expect(p.skippedOpenDash, 0);
    await press(find.byKey(const ValueKey('opendash-later'), skipOffstage: false));
    expect(banner, findsNothing);
    expect(find.byKey(const ValueKey('opendash-skipped'), skipOffstage: false), findsNothing);
    expect(p.skippedOpenDash, 0, reason: 'Later is not a skip: the phone may still send it');
  });

  test('Later puts one build off for three days, and no other', () {
    final at = DateTime(2026, 12, 22, 10);
    final later = '2050:${at.millisecondsSinceEpoch}';
    expect(updatePutOff(later, 2050, at.add(const Duration(days: 2))), isTrue);
    expect(updatePutOff(later, 2050, at.add(const Duration(days: 3, minutes: 1))), isFalse);
    expect(updatePutOff(later, 2051, at), isFalse, reason: 'a newer build is offered afresh');
    expect(updatePutOff(later, 2050, at.subtract(const Duration(hours: 1))), isFalse, reason: 'a clock set back');
    expect(updatePutOff('', 2050, at), isFalse);
    expect(updatePutOff('junk', 2050, at), isFalse);
  });

  testWidgets('a scooter already on the beta channel shows it, with nothing to hand over', (t) async {
    final seen = <String>[];
    await _open(t, FakeAdb(answers: _scooter(beta: true)), seen);
    await t.scrollUntilVisible(_switch, 200, scrollable: find.byType(Scrollable).first);
    expect(_on(t), isTrue);
    expect(find.text('This scooter is on Beta.'), findsOneWidget);
    expect(seen, contains(_list));
    expect(find.textContaining('The scooter switches'), findsNothing);
  });

  testWidgets('a pick made earlier is remembered', (t) async {
    final seen = <String>[];
    await _open(t, FakeAdb(answers: _scooter(beta: false)), seen, pick: true);
    await t.scrollUntilVisible(_switch, 200, scrollable: find.byType(Scrollable).first);
    expect(_on(t), isTrue);
    expect(find.textContaining('The scooter switches to Beta'), findsOneWidget);
  });

  testWidgets('a scooter on a beta ahead of the newest stable is offered no older build', (t) async {
    final seen = <String>[];
    await _open(t, FakeAdb(answers: _scooter(beta: false, build: 40150)), seen);
    expect(find.textContaining('Update to'), findsNothing);
    expect(find.byKey(const ValueKey('opendash-update')), findsNothing);
    await t.scrollUntilVisible(find.text('Start OpenDash'), 200);
    await t.ensureVisible(find.text('Start OpenDash'));
    expect(find.text('Start OpenDash'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Install from a file'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Reinstall'), findsNothing, reason: 'Android refuses an older build');
  });

  testWidgets('an older OpenDash with nothing newer: the switch still picks releases, but promises the scooter nothing', (t) async {
    final seen = <String>[];
    final old = MockClient((req) async {
      final u = req.url.toString();
      if (u == _latest) return http.Response(jsonEncode(_gh('0.3.9')), 200);
      if (u == 'https://dl/0.3.9.json') {
        return http.Response(jsonEncode({'version': '0.3.9', 'build': 30900, 'apk': 'o-0.3.9.apk', 'sha256': 'ab'}), 200);
      }
      return http.Response('', 404);
    });
    await _open(t, FakeAdb(answers: _scooter(build: 30900)), seen, pick: true, github: old);
    await t.scrollUntilVisible(_switch, 200, scrollable: find.byType(Scrollable).first);
    expect(_on(t), isTrue);
    expect(find.textContaining('The scooter switches'), findsNothing);
  });
}
