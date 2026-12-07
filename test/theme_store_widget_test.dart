import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/state/theme_store.dart';
import 'package:opendash_companion/store/pack_handoff.dart';
import 'package:opendash_companion/ui/make_theme_screen.dart';
import 'package:opendash_companion/ui/open_pack_screen.dart';

import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

Map<String, String> withOpenDash({int build = kOpenDashPackBuild}) => {
      'pm path com.olaelectric.hmiclient': 'package:/x.apk',
      'dumpsys package in.abhijithvijayan.opendash': 'versionCode=$build\nversionName=0.7.0\n',
      'cat $kOpenDashInbox/accepts.json': jsonEncode({'v': 1, 'auto': false, 'installed': build, 'skipped': 0}),
    };

Future<FakeAdb> connected(WidgetTester t, {int build = kOpenDashPackBuild}) async {
  final adb = FakeAdb(answers: withOpenDash(build: build));
  await pumpApp(t, prefs: {'ack_version': 2}, adb: adb);
  await t.enterText(find.byType(TextField), '10.1.1.5');
  await t.tap(find.text('Connect'));
  await t.pumpAndSettle();
  return adb;
}

Future<void> open(WidgetTester t, Widget screen) async {
  final nav = Navigator.of(t.element(find.byKey(const ValueKey('theme-store'))));
  nav.push(MaterialPageRoute<void>(builder: (_) => screen));
  await t.pumpAndSettle();
}

Future<void> tapOn(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

/// Waits for work that goes through real files (the inbox's temporary copies).
Future<void> settleIo(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
  }
}

Future<Uint8List> darkPng() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 500, 300), Paint()..color = const Color(0xFF080A0E));
  final img = await rec.endRecording().toImage(500, 300);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  tearDown(CompanionCatalog.resetForTest);
  final minimal = File('test/fixtures/theme_packs/minimal.odtheme').readAsBytesSync();

  testWidgets('a scooter with OpenDash offers Make your own and Open a theme file', (t) async {
    await connected(t);
    await t.scrollUntilVisible(find.byKey(const ValueKey('theme-store')), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Make your own'), findsOneWidget);
    expect(find.text('Open a theme file'), findsOneWidget);
    await tapOn(t, find.byKey(const ValueKey('make-own')));
    expect(find.byKey(const ValueKey('pick-picture')), findsOneWidget);
  });

  testWidgets('a theme file is shown with its credits and sent as one of the rider\'s own, with a trial', (t) async {
    final adb = await connected(t);
    await t.scrollUntilVisible(find.byKey(const ValueKey('theme-store')), 300, scrollable: find.byType(Scrollable).first);
    await open(t, OpenPackScreen(initial: minimal));
    expect(find.byKey(const ValueKey('pack-name')), findsOneWidget);
    expect(find.text('Dark only · version 1'), findsOneWidget);
    expect(find.text('By OpenDash · CC0-1.0'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('send-pack')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('send-pack')));
    await settleIo(t, () => adb.log.any((l) => l.contains('am broadcast')));
    final sha = sha256Hex(minimal);
    expect(adb.pushedBytes['$kOpenDashInbox/theme-packs/$sha.odtheme.part'], minimal);
    final pending = jsonDecode(utf8.decode(adb.pushedBytes['$kOpenDashInbox/theme-pack-pending.json.part']!));
    expect(pending, {'v': 1, 'packs': [{'sha256': sha, 'space': 'local', 'sourceName': 'Yours'}], 'try': sha});
    final container = ProviderScope.containerOf(t.element(find.byType(Scaffold).first));
    expect(container.read(storeBookProvider).allSent.values.single['local/dusk']!.version, 1);
  });

  testWidgets('a theme file that does not pass says why and offers no Send', (t) async {
    await connected(t);
    await t.scrollUntilVisible(find.byKey(const ValueKey('theme-store')), 300, scrollable: find.byType(Scrollable).first);
    await open(t, OpenPackScreen(initial: File('test/fixtures/theme_packs/full.odtheme').readAsBytesSync()));
    await t.scrollUntilVisible(find.byKey(const ValueKey('pack-refusals')), 200, scrollable: find.byType(Scrollable).last);
    expect(find.byKey(const ValueKey('pack-refusals')), findsOneWidget);
    expect(find.textContaining('layout of its own'), findsOneWidget);
    expect(find.byKey(const ValueKey('send-pack')), findsNothing);
  });

  testWidgets('an older OpenDash is sent to only after the rider is told', (t) async {
    final adb = await connected(t, build: 59959);
    await t.scrollUntilVisible(find.byKey(const ValueKey('theme-store')), 300, scrollable: find.byType(Scrollable).first);
    await open(t, OpenPackScreen(initial: minimal));
    await tapOn(t, find.byKey(const ValueKey('send-pack')));
    expect(find.text('Send anyway?'), findsOneWidget);
    await tapOn(t, find.text('Cancel'));
    expect(adb.log.where((l) => l.contains('theme-pack')), isEmpty);
  });

  testWidgets('a dark picture under Classic passes the live check and goes as the rider\'s own picture', (t) async {
    final adb = await connected(t);
    await t.scrollUntilVisible(find.byKey(const ValueKey('theme-store')), 300, scrollable: find.byType(Scrollable).first);
    final png = (await t.runAsync(darkPng))!;
    await open(t, MakeThemeScreen(initial: png));
    for (var i = 0; i < 30; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 300));
    }
    await t.scrollUntilVisible(find.textContaining('Picked from how light the picture is'), 200, scrollable: find.byType(Scrollable).last);
    await t.scrollUntilVisible(find.byKey(const ValueKey('send-own')), 200, scrollable: find.byType(Scrollable).last);
    expect(find.textContaining('Readable'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('send-own')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('send-own')));
    await settleIo(t, () => adb.log.any((l) => l.contains('am broadcast')));
    final pending = jsonDecode(utf8.decode(adb.pushedBytes['$kOpenDashInbox/own-picture-pending.json.part']!)) as Map;
    expect([pending['theme'], pending['side'], pending['lock'], pending['extra']], ['classic', 'dark', null, 0.0]);
    expect(pending['dash'], hasLength(64));
  });
}
