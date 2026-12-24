import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/live_view.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/scooter_preview_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';
import 'fake_live_video.dart';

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

Future<FakeAdb> _show(WidgetTester t, RestartCheck check, {FakeLiveVideo? video, RestartCheck Function()? checkNow}) async {
  // A phone held upright, so the page's text below the picture is built.
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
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
    liveVideoProvider.overrideWithValue(video ?? FakeLiveVideo()),
  ]);
  addTearDown(container.dispose);
  await t.runAsync(() => container.read(connectionProvider.notifier).connect('10.1.1.5'));
  adb.log.clear();
  await t.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(home: ScooterPreviewScreen(check: (_) async => checkNow?.call() ?? check)),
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

  group('live view', () {
    Iterable<String> cleanups(FakeAdb adb) => adb.log.where((c) => c == kLiveCleanup);

    testWidgets('parked: Live streams, and stops when the app goes away', (t) async {
      final video = FakeLiveVideo();
      var checks = 0;
      final adb = await _show(t, _parked, video: video, checkNow: () {
        checks++;
        return _parked;
      });
      expect(video.log, isEmpty, reason: 'never without the rider asking');
      await t.tap(find.byKey(const ValueKey('preview-live')));
      await t.pump();
      await t.pump();
      expect(adb.pushed.keys, [kLiveJar]);
      expect(video.log, [startsWith('start scrcpy_')]);
      expect(find.byKey(const ValueKey('preview-live-video')), findsOneWidget);
      expect(find.byType(Texture), findsOneWidget);

      // While live, the still is not captured; the parked check goes on.
      final shots = adb.log.where((c) => c.startsWith('screencap')).length;
      final checked = checks;
      await t.pump(const Duration(seconds: 11));
      await t.pump();
      expect(adb.log.where((c) => c.startsWith('screencap')), hasLength(shots));
      expect(checks, checked + 2);

      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      expect(video.log, hasLength(1), reason: 'a shade over the app keeps it');
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump();
      await t.pump();
      expect(video.log.last, 'stop');
      expect(cleanups(adb), isNotEmpty);

      // Back in front, the check runs again and it comes back.
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      await t.pump();
      await t.pump();
      expect(video.log.where((l) => l.startsWith('start')), hasLength(2));

      await t.pumpWidget(const SizedBox());
      await t.pump();
      expect(video.log.last, 'stop');
    });

    testWidgets('stops, and turns off, when OpenDash stops saying parked', (t) async {
      final video = FakeLiveVideo();
      var check = _parked;
      final adb = await _show(t, _parked, video: video, checkNow: () => check);
      await t.tap(find.byKey(const ValueKey('preview-live')));
      await t.pump();
      await t.pump();
      expect(video.log, hasLength(1));
      check = _moving;
      await t.pump(const Duration(seconds: 6));
      await t.pump();
      await t.pump();
      expect(video.log.last, 'stop');
      expect(cleanups(adb), isNotEmpty);
      expect(find.byKey(const ValueKey('preview-live-video')), findsNothing);
      expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('preview-live'))).value, isFalse);
      // Parked again: it stays off until the rider asks.
      check = _parked;
      await t.pump(const Duration(seconds: 6));
      await t.pump();
      expect(video.log.where((l) => l.startsWith('start')), hasLength(1));
    });

    testWidgets('not parked or unknown: Live cannot be turned on', (t) async {
      final video = FakeLiveVideo();
      await _show(t, RestartCheck.unknown, video: video);
      expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('preview-live'))).onChanged, isNull);
      await t.tap(find.byKey(const ValueKey('preview-live')));
      await t.pump();
      expect(video.log, isEmpty);
    });

    testWidgets('a failed start keeps the still and says so', (t) async {
      final video = FakeLiveVideo()..failWith = const LiveFailure('decoder');
      final adb = await _show(t, _parked, video: video);
      await t.tap(find.byKey(const ValueKey('preview-live')));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('preview-live-error')), findsOneWidget);
      expect(cleanups(adb), isNotEmpty);
      expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('preview-live'))).value, isFalse);
      final shots = adb.log.where((c) => c.startsWith('screencap')).length;
      await t.pump(const Duration(seconds: 6));
      await t.pump();
      expect(adb.log.where((c) => c.startsWith('screencap')).length, shots + 1);
    });

    testWidgets('a stream that ends by itself is cleaned up and falls back to the still', (t) async {
      final video = FakeLiveVideo();
      final adb = await _show(t, _parked, video: video);
      await t.tap(find.byKey(const ValueKey('preview-live')));
      await t.pump();
      await t.pump();
      adb.log.clear();
      video.endedWith!('ended');
      await t.pump();
      await t.pump();
      expect(cleanups(adb), hasLength(1));
      expect(find.byKey(const ValueKey('preview-live-video')), findsNothing);
      expect(find.byKey(const ValueKey('preview-live-error')), findsOneWidget);
    });
  });
}
