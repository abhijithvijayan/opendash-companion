import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/main.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/manual_key_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';
import 'theme_handoff_test.dart' show useChannels;

const _stock = {'pm path com.olaelectric.hmiclient': 'package:/x.apk'};

Map<String, String> _withOpenDash(String theme, {int build = 40000, bool? beta}) => {
      ..._stock,
      'dumpsys package in.abhijithvijayan.opendash': 'versionCode=$build\nversionName=0.4.0\n',
      'cat $kOpenDashInbox/accepts.json': jsonEncode({
        'v': 1,
        'auto': false,
        'installed': build,
        'skipped': 0,
        'beta': ?beta,
        'usage': {
          'payload': {'theme': theme},
        },
      }),
      'am start': 'Status: ok',
    };

/// GitHub offering OpenDash [version] as build [build]; null: nothing found.
MockClient _github({String version = '0.4.0', int? build = 40000}) => MockClient((req) async {
      final u = req.url.toString();
      if (build == null) return http.Response('', 404);
      if (u == 'https://api.github.com/repos/$kOpenDashRepo/releases/latest') {
        return http.Response(jsonEncode({
          'tag_name': 'v$version',
          'prerelease': false,
          'body': 'n',
          'assets': [
            {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/r.json'},
            {'name': 'o-$version.apk', 'browser_download_url': 'https://dl/o.apk'},
          ],
        }), 200);
      }
      if (u == 'https://dl/r.json') {
        return http.Response(jsonEncode({'version': version, 'build': build, 'apk': 'o-$version.apk', 'sha256': 'ab'}), 200);
      }
      return http.Response('', 404);
    });

/// GitHub offering OpenDash 0.5.0, build 40001, on either channel, with an
/// APK whose checksum matches, for an install that runs to the end.
MockClient _githubApk() {
  final apk = utf8.encode('apk');
  final release = {
    'tag_name': 'v0.5.0',
    'prerelease': false,
    'body': 'n',
    'assets': [
      {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/r.json'},
      {'name': 'o-0.5.0.apk', 'browser_download_url': 'https://dl/o.apk'},
    ],
  };
  return MockClient((req) async => switch (req.url.toString()) {
        'https://api.github.com/repos/$kOpenDashRepo/releases/latest' => http.Response(jsonEncode(release), 200),
        final u when u.startsWith('https://api.github.com/repos/$kOpenDashRepo/releases?') =>
          http.Response(jsonEncode([release]), 200),
        'https://dl/r.json' => http.Response(
            jsonEncode({'version': '0.5.0', 'build': 40001, 'apk': 'o-0.5.0.apk', 'sha256': sha256.convert(apk).toString()}),
            200),
        'https://dl/o.apk' => http.Response.bytes(apk, 200),
        _ => http.Response('', 404),
      });
}

Future<void> _open(WidgetTester t, Adb adb, {MockClient? github}) async {
  final tmp = Directory.systemTemp.createTempSync('companion-theme-test');
  SharedPreferences.setMockInitialValues({'ack_version': kAckVersion});
  final p = Prefs(await SharedPreferences.getInstance());
  await t.pumpWidget(ProviderScope(overrides: [
    prefsProvider.overrideWithValue(p),
    adbProvider.overrideWithValue(adb),
    pauseProvider.overrideWithValue((d) async {}),
    publicKeyProvider.overrideWith((ref) async => 'QAAAAKEY opendash-companion'),
    httpProvider.overrideWithValue(github ?? _github()),
    inspectProvider.overrideWithValue((path) async => ApkInfo(
        packageName: kOpenDashPackage, versionName: '0.5.0', versionCode: 40001, certSha256: [kOpenDashCertSha256])),
    downloadDirProvider.overrideWithValue(Directory('${tmp.path}/downloads')),
    appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/companion.log'))),
    reportsDirProvider.overrideWithValue(Directory('${tmp.path}/reports')),
  ], child: const CompanionApp()));
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextField), '10.1.1.5');
  await t.tap(find.text('Connect'));
  await t.pumpAndSettle();
  await _tab(t, 'tab-themes');
}

/// Themes are chosen on the Themes tab; installs are on the Scooter tab.
Future<void> _tab(WidgetTester t, String key) async {
  await t.tap(key == 'tab-themes' ? find.byKey(ValueKey(key)) : find.text('Scooter'));
  await t.pumpAndSettle();
}

/// Scrolls the screen to [f], then the theme row to it, if it is a tile.
Future<void> _reveal(WidgetTester t, Finder f, double delta) async {
  await t.scrollUntilVisible(f, delta, scrollable: find.byType(Scrollable).first);
  await t.ensureVisible(f);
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
  tearDown(CompanionCatalog.resetForTest);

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
    await _reveal(t, find.byKey(const ValueKey('theme-apex')), 200);
    expect(_selected(t, 'apex'), isTrue);
    expect(find.byKey(const ValueKey('apply-theme')), findsNothing, reason: 'nothing to do: the line says why');
    await _reveal(t, find.text('Updates keep the theme in use unless you pick another here.'), 200);
    await _reveal(t, find.byKey(const ValueKey('theme-classic')), -200);
    await _tap(t, find.byKey(const ValueKey('theme-classic')));
    await _reveal(t, find.text('Use Classic now'), 200);
    await _tap(t, find.byKey(const ValueKey('apply-theme')));
    await t.tap(find.text('Use Classic'));
    // The payload goes through a real temporary file.
    for (var i = 0; i < 100 && !adb.log.any((c) => c.startsWith('am start')); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    const pending = '$kOpenDashInbox/theme-pending.json';
    expect(jsonDecode(utf8.decode(adb.pushedBytes['$pending.part']!)), {'v': 1, 'theme': 'classic', 'from': 'companion'});
    expect(adb.log, containsAllInOrder(['am force-stop $kOpenDashPackage', 'mv $pending.part $pending', 'am start -W -n $kOpenDashActivity']));
  });

  testWidgets('no theme to pick while the only OpenDash on offer is one that ignores it', (t) async {
    await _open(t, FakeAdb(answers: _stock), github: _github(version: '0.3.9', build: 30900));
    expect(find.text('Dashboard theme'), findsNothing);
    await _tab(t, 'scooter');
    expect(find.text('Install OpenDash 0.3.9'), findsOneWidget);
    expect(find.byKey(const ValueKey('open-themes')), findsNothing);
  });

  testWidgets('nor with nothing on offer: a file\'s OpenDash is not known before it is picked', (t) async {
    await _open(t, FakeAdb(answers: _stock), github: _github(build: null));
    expect(find.text('Dashboard theme'), findsNothing);
  });

  testWidgets('an older OpenDash installed: the theme can be picked for the update, not used now', (t) async {
    await _open(t, FakeAdb(answers: {..._withOpenDash('classic', build: 30900), 'cat $kOpenDashInbox/accepts.json': jsonEncode({'v': 1, 'auto': false, 'installed': 30900, 'skipped': 0})}));
    await _tab(t, 'scooter');
    expect(find.text('OpenDash 0.4.0 is out'), findsOneWidget);
    await _tab(t, 'tab-themes');
    await _reveal(t, find.byKey(const ValueKey('theme-apex')), 200);
    await _tap(t, find.byKey(const ValueKey('theme-apex')));
    expect(find.textContaining('Update OpenDash on the scooter before changing its theme here.'), findsOneWidget);
    expect(find.byKey(const ValueKey('apply-theme')), findsNothing, reason: 'the line explains why this OpenDash cannot take the theme yet');
  });

  testWidgets('an older OpenDash installed and nothing newer: no theme to pick', (t) async {
    await _open(t, FakeAdb(answers: _withOpenDash('classic', build: 30900)), github: _github(version: '0.3.9', build: 30900));
    await t.pumpAndSettle();
    expect(find.text('Dashboard theme'), findsNothing);
  });

  group('from the catalogue', () {
    Finder tile(String id) => find.byKey(ValueKey('theme-$id'));

    testWidgets('a theme with no preview in this app gets a tile with its name', (t) async {
      await t.runAsync(useChannels);
      await _open(t, FakeAdb(answers: _withOpenDash('classic', build: 40001, beta: true)), github: _github(version: '0.5.0', build: 40001));
      await _reveal(t, tile('nova'), 200);
      expect(find.descendant(of: tile('nova'), matching: find.byKey(const ValueKey('theme-placeholder'))), findsOneWidget);
      expect(find.descendant(of: tile('nova'), matching: find.text('Nova')), findsNWidgets(2));
      expect(find.text('A test theme'), findsOneWidget);
      expect(find.descendant(of: tile('apex'), matching: find.byKey(const ValueKey('theme-placeholder'))), findsNothing);
      for (final id in ['dusk', 'mono', 'odd']) {
        expect(tile(id), findsNothing, reason: id);
      }
    });

    testWidgets('on stable a beta theme is not offered, unless it is the one in use', (t) async {
      await t.runAsync(useChannels);
      await _open(t, FakeAdb(answers: _withOpenDash('classic', build: 40001, beta: false)), github: _github(version: '0.5.0', build: 40001));
      await _reveal(t, tile('apex'), 200);
      expect(tile('nova'), findsNothing);
    });

    testWidgets("the scooter's beta theme stays listed, and chosen, on stable", (t) async {
      await t.runAsync(useChannels);
      await _open(t, FakeAdb(answers: _withOpenDash('nova', build: 40001, beta: false)), github: _github(version: '0.5.0', build: 40001));
      await _reveal(t, tile('nova'), 200);
      expect(_selected(t, 'nova'), isTrue);
    });

    testWidgets('a beta theme picked with Beta updates on is not used now on a scooter still on stable', (t) async {
      await t.runAsync(useChannels);
      final adb = FakeAdb(answers: _withOpenDash('classic', build: 40001, beta: false));
      await _open(t, adb, github: _github(version: '0.5.0', build: 40001));
      await _tab(t, 'scooter');
      await _reveal(t, find.byKey(const ValueKey('beta-updates')), 200);
      await _tap(t, find.descendant(of: find.byKey(const ValueKey('beta-updates')), matching: find.text('Beta')));
      await _tab(t, 'tab-themes');
      await _reveal(t, tile('nova'), 200);
      await _tap(t, tile('nova'));
      expect(_selected(t, 'nova'), isTrue);
      expect(find.textContaining('OpenDash switches to Nova with the next install or update.'), findsOneWidget);
      expect(find.byKey(const ValueKey('apply-theme')), findsNothing, reason: 'OpenDash, still on stable, would refuse it');
      await _tap(t, tile('apex'));
      expect(find.text('Use Apex now'), findsOneWidget, reason: 'a stable theme can still be used now');
    });

    testWidgets('a beta theme picked with Beta updates on goes with a first install, after the channel', (t) async {
      await t.runAsync(useChannels);
      final adb = FakeAdb(answers: {..._stock, 'am start': 'Status: ok'});
      await _open(t, adb, github: _githubApk());
      await _tab(t, 'scooter');
      await _reveal(t, find.byKey(const ValueKey('beta-updates')), 200);
      await _tap(t, find.descendant(of: find.byKey(const ValueKey('beta-updates')), matching: find.text('Beta')));
      await _tab(t, 'tab-themes');
      await _reveal(t, tile('nova'), 200);
      await _tap(t, tile('nova'));
      await _tab(t, 'scooter');
      await _tap(t, find.text('Install OpenDash 0.5.0'));
      await t.tap(find.text('Install'));
      bool moved(String file) => adb.log.contains('mv $kOpenDashInbox/$file.part $kOpenDashInbox/$file');
      for (var i = 0; i < 100 && !(moved('theme-pending.json') && moved('channel-pending.json')); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(seconds: 1));
      }
      Object? sent(String file) => jsonDecode(utf8.decode(adb.pushedBytes['$kOpenDashInbox/$file.part']!));
      expect(sent('channel-pending.json'), {'v': 1, 'beta': true, 'from': 'companion'});
      expect(sent('theme-pending.json'), {'v': 1, 'theme': 'nova', 'from': 'companion'});
      // OpenDash judges the theme by the channel it holds when it reads it.
      expect(
          adb.log,
          containsAllInOrder([
            'mv $kOpenDashInbox/channel-pending.json.part $kOpenDashInbox/channel-pending.json',
            'mv $kOpenDashInbox/theme-pending.json.part $kOpenDashInbox/theme-pending.json',
          ]));
    });

    testWidgets('a theme for a newer OpenDash is offered with the update to it, not to use now', (t) async {
      await t.runAsync(useChannels);
      await _open(t, FakeAdb(answers: _withOpenDash('classic', build: 40001)), github: _github(version: '0.6.0', build: 50000));
      await _reveal(t, tile('mono'), 200);
      await _tap(t, tile('mono'));
      expect(find.textContaining('OpenDash switches to Mono with the next install or update.'), findsOneWidget);
      expect(find.byKey(const ValueKey('apply-theme')), findsNothing);
    });
  });
}
