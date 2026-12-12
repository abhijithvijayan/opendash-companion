import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/scooter_preview_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

/// A 1280x768 PNG header: all the preview reads of it.
Uint8List _png() {
  final b = Uint8List(33);
  b.setAll(0, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  ByteData.sublistView(b, 16, 24)
    ..setUint32(0, 1280)
    ..setUint32(4, 768);
  return b;
}

FakeAdb _adb() => FakeAdb(
  answers: const {'pm path com.olaelectric.hmiclient': 'package:/x.apk'},
  onShell: (cmd) => cmd == 'screencap -p | base64'
      ? ShellReply(output: '${base64.encode(_png())}\n', exitCode: 0)
      : null,
);

Future<FakeAdb> _show(WidgetTester t, RestartCheck check) async {
  final tmp = Directory.systemTemp.createTempSync('preview-test');
  addTearDown(() => tmp.deleteSync(recursive: true));
  SharedPreferences.setMockInitialValues({});
  final prefs = Prefs(await SharedPreferences.getInstance());
  final adb = _adb();
  final container = ProviderContainer(overrides: [
    prefsProvider.overrideWithValue(prefs),
    adbProvider.overrideWithValue(adb),
    pauseProvider.overrideWithValue((d) async {}),
    appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/log'))),
  ]);
  addTearDown(container.dispose);
  await t.runAsync(() => container.read(connectionProvider.notifier).connect('10.1.1.5'));
  adb.log.clear();
  await t.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(home: ScooterPreviewScreen(check: (_) async => check)),
  ));
  await t.pump();
  await t.pump();
  return adb;
}

const _parked = RestartCheck(answered: true, live: true, ok: true);
const _moving = RestartCheck(answered: true, live: true, ok: false, why: 'Park the scooter to restart');

void main() {
  test('the parked check decides live, on demand, or nothing', () {
    expect(previewMode(_parked), PreviewMode.live);
    expect(previewMode(_moving), PreviewMode.refused);
    expect(previewMode(RestartCheck.unknown), PreviewMode.onDemand);
  });

  test('a capture comes through the shell, never a file on the head unit', () async {
    final adb = _adb();
    final png = await captureScooterScreen(adb);
    expect(png, isNotNull);
    expect(pngAspectRatio(png!), 1280 / 768);
    expect(adb.log, ['screencap -p | base64']);
    expect(adb.pushed, isEmpty);
  });

  testWidgets('parked: captured at once, then no faster than every 5 s', (t) async {
    final adb = await _show(t, _parked);
    expect(adb.log.where((c) => c.startsWith('screencap')), hasLength(1));
    await t.pump(const Duration(seconds: 4));
    expect(adb.log.where((c) => c.startsWith('screencap')), hasLength(1));
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(adb.log.where((c) => c.startsWith('screencap')), hasLength(2));
    // In the background nothing more is captured.
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(seconds: 30));
    expect(adb.log.where((c) => c.startsWith('screencap')), hasLength(2));
    expect(adb.log.any((c) => c.contains('/data/local/tmp')), isFalse);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('not parked: nothing is captured', (t) async {
    final adb = await _show(t, _moving);
    expect(adb.log.where((c) => c.startsWith('screencap')), isEmpty);
    expect(find.byKey(const ValueKey('preview-error')), findsOneWidget);
    await t.pump(const Duration(seconds: 20));
    expect(adb.log.where((c) => c.startsWith('screencap')), isEmpty);
  });

  testWidgets('unknown: a still, only when the rider asks', (t) async {
    final adb = await _show(t, RestartCheck.unknown);
    expect(adb.log.where((c) => c.startsWith('screencap')), isEmpty);
    await t.pump(const Duration(seconds: 20));
    expect(adb.log.where((c) => c.startsWith('screencap')), isEmpty);
    expect(find.textContaining('one picture at a time'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('preview-capture')));
    await t.pump();
    await t.pump();
    expect(adb.log.where((c) => c.startsWith('screencap')), hasLength(1));
    await t.pump(const Duration(seconds: 20));
    expect(adb.log.where((c) => c.startsWith('screencap')), hasLength(1));
  });
}
