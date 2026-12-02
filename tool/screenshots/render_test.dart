// Renders the README's screenshots of the scooter flow against a fake
// scooter at 192.168.1.42, in a 1080x2340 phone, light theme. Lives outside
// test/, so `flutter test` does not run it. Run:
//   flutter test tool/screenshots/render_test.dart \
//     --dart-define=COMPANION_VERSION=0.3.0-beta.1 --dart-define=COMPANION_BUILD=8
// PNGs land in build/screenshots at full size; scale them to 554x1200 for
// screenshots/ (magick build/screenshots/x.png -resize 554x1200 screenshots/x.png).
// SHOT_OPENDASH (an environment variable) is the OpenDash version shown,
// 0.4.0 unless set; its build comes from ../opendash/scripts/build-number.sh.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/flows.dart';
import 'package:opendash_companion/main.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/manual_key_screen.dart';
import 'package:opendash_companion/ui/progress_screen.dart';
import 'package:opendash_companion/ui/sealed_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/fake_adb.dart';

const phone = Size(1080, 2340);
const dpr = 2.625;
const out = 'build/screenshots';
final version = Platform.environment['SHOT_OPENDASH'] ?? '0.4.0';
final build = int.parse(Process.runSync('bash', ['scripts/build-number.sh', version], workingDirectory: '../opendash').stdout.toString().trim());

/// A scooter with the stock dashboard and no OpenDash, until the install.
class _Scooter extends FakeAdb {
  _Scooter() : super(answers: {});
  bool installed = false;

  @override
  Future<ConnectOutcome> connect(String host) async => ConnectOutcome.ok;

  @override
  Future<ShellReply> shell(String cmd) async {
    String reply = '';
    if (cmd.startsWith('pm path $kStockPackage')) reply = 'package:/system/app/hmi.apk';
    if (cmd.startsWith('dumpsys package $kOpenDashPackage')) {
      reply = installed ? 'versionCode=$build\nversionName=$version\n' : 'Unable to find package: $kOpenDashPackage\n';
    }
    if (cmd.startsWith('cmd package resolve-activity')) reply = installed ? '$kOpenDashActivity\n' : '$kStockActivity\n';
    if (cmd.startsWith('wm density')) reply = 'Physical density: 240\n';
    if (cmd.startsWith('pm list packages -3')) reply = installed ? 'package:$kOpenDashPackage\n' : '';
    if (cmd.startsWith('ls -ln $kOpenDashLogDir')) {
      reply = [
        '-rw-rw---- 1 10123 10123 22480 2026-11-29 18:02 opendash.jsonl',
        '-rw-rw---- 1 10123 10123 3145728 2026-11-29 17:40 bus-2026-11-29.jsonl',
        '-rw-rw---- 1 10123 10123 1887436 2026-11-28 09:12 burst-2026-11-28.jsonl',
      ].join('\n');
    }
    return ShellReply(output: reply, exitCode: 0);
  }
}

MockClient _github() => MockClient((req) async {
      if (req.url.host == 'api.github.com') {
        return http.Response(
            jsonEncode({
              'tag_name': 'v$version',
              'body': 'notes',
              'published_at': '2026-11-25T00:00:00Z',
              'assets': [
                {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/j'},
                {'name': 'opendash-$version.apk', 'browser_download_url': 'https://dl/o.apk'},
              ],
            }),
            200);
      }
      return http.Response(jsonEncode({'version': version, 'build': build, 'apk': 'opendash-$version.apk', 'sha256': 'ab'}), 200);
    });

Future<void> _loadFonts() async {
  Future<void> load(String family, String path) async {
    final bytes = File(path).readAsBytesSync();
    await (FontLoader(family)..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)))).load();
  }

  await load('Archivo', 'assets/fonts/Archivo-Variable.ttf');
  // Widget tests have no system monospace font for the ADB key fields.
  await load('monospace', 'assets/fonts/Archivo-Variable.ttf');
  final root = Platform.environment['FLUTTER_ROOT'];
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) await load('MaterialIcons', icons.path);
}

void main() {
  testWidgets('render the README screenshots', timeout: Timeout.none, (t) async {
    // ignore: avoid_print
    print('OpenDash $version, build $build');
    await _loadFonts();
    t.view.physicalSize = phone;
    t.view.devicePixelRatio = dpr;
    t.view.padding = const FakeViewPadding(top: 24 * dpr, bottom: 16 * dpr);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);

    final tmp = Directory.systemTemp.createTempSync('shots');
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({'make_home': true});
    final prefs = Prefs(await SharedPreferences.getInstance());
    final adb = _Scooter();
    final log = AppLog(File('${tmp.path}/companion.log'))..add('connected to 192.168.1.42');
    final key = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
      key: key,
      child: ProviderScope(overrides: [
        prefsProvider.overrideWithValue(prefs),
        adbProvider.overrideWithValue(adb),
        publicKeyProvider.overrideWith((ref) async => 'QAAAAKEY opendash-companion'),
        httpProvider.overrideWithValue(_github()),
        appLogProvider.overrideWithValue(log),
        reportsDirProvider.overrideWithValue(Directory('${tmp.path}/reports')),
      ], child: const CompanionApp()),
    ));
    Directory(out).createSync(recursive: true);

    /// Lets images decode (that happens off the fake clock), then settles.
    Future<void> settle() async {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await t.pump(const Duration(seconds: 1));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await t.pump(const Duration(milliseconds: 500));
    }

    Future<void> shot(String name) async {
      await settle();
      final render = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await t.runAsync(() async {
        final image = await render.toImage(pixelRatio: dpr);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
      // ignore: avoid_print
      print('  $out/$name.png');
    }

    await settle();
    expect(find.text('Before you start'), findsOneWidget);
    await shot('before-you-start');
    final ack = find.byType(Scrollable).first;
    final accept = find.text('I understand');
    await t.scrollUntilVisible(accept, 600, scrollable: ack);
    await settle();
    await t.tap(find.byType(Checkbox));
    await settle();
    await shot('terms-accept');
    await t.tap(accept);
    await settle();
    expect(find.text('Connect'), findsOneWidget);
    await shot('connect');

    await t.tap(find.byIcon(Icons.info_outline_rounded).first, warnIfMissed: false);
    await settle();
    if (find.text('About').evaluate().isNotEmpty) {
      await shot('about-share-logs');
      await t.pageBack();
      await settle();
    }

    await t.enterText(find.byType(TextField), '192.168.1.42');
    await t.tap(find.text('Connect'));
    await settle();
    expect(find.text('Your scooter'), findsOneWidget);
    await shot('scooter');
    await t.scrollUntilVisible(find.text('Release channel'), 300, scrollable: find.byType(Scrollable).first);
    await t.drag(find.byType(Scrollable).first, const Offset(0, -120));
    await shot('release-channel');
    await t.drag(find.byType(Scrollable).first, const Offset(0, 4000));
    await settle();

    // The dialog's own button would start a real download; this closes it
    // and runs the same steps, each taking a moment instead.
    await t.tap(find.text('Install OpenDash $version'));
    await settle();
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.pop(false);
    final container = ProviderScope.containerOf(t.element(find.byType(CompanionApp)));
    final real = githubInstallOps(adb, _github(),
        Release(version: version, build: build, sha256: 'ab', apkUrl: 'https://dl/o.apk', apkName: 'opendash-$version.apk'), tmp,
        inspect: (_) async => throw UnimplementedError(), makeHome: true);
    final op = Operation(real.title, [
      for (final s in real.steps)
        (
          OpStep(s.id, s.label),
          (OpStep st, void Function() changed) async {
            if (s.id == 'download') {
              for (var p = 0; p <= 20; p++) {
                st.progress = p / 20;
                changed();
                await Future<void>.delayed(const Duration(milliseconds: 100));
              }
            } else {
              await Future<void>.delayed(const Duration(milliseconds: 400));
            }
            if (s.id == 'install') adb.installed = true;
          },
        ),
    ]);
    container.read(operationProvider.notifier).start(op);
    nav.push(MaterialPageRoute<void>(builder: (_) => const ProgressScreen()));
    // Frame by frame: a route's animation starts on the first frame it sees.
    for (var i = 0; i < 31; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final render = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await t.runAsync(() async {
      final image = await render.toImage(pixelRatio: dpr);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File('$out/installing.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
    for (var i = 0; i < 20 && find.text('All done').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(find.text('All done'), findsOneWidget);
    await shot('done');
    await t.tap(find.text('Done'));
    await settle();
    await shot('installed');

    final clear = find.text('Clear logs from scooter');
    await t.scrollUntilVisible(clear, 300, scrollable: find.byType(Scrollable).first);
    await t.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await shot('problem-actions');

    await t.tap(find.text('Share logs'));
    await settle();
    expect(find.text('Which logs?'), findsOneWidget);
    await shot('share-logs');
    await t.pageBack();
    await settle();

    await t.tap(find.text('Clear logs from scooter'));
    await settle();
    expect(find.text('Clear logs from the scooter?'), findsOneWidget);
    await shot('clear-logs');
    await t.tap(find.text('Cancel'));
    await settle();

    // The two setup screens shown when automatic access fails.
    nav.push(MaterialPageRoute<void>(builder: (_) => const ManualKeyScreen(host: '192.168.1.42')));
    await shot('set-up-access');
    nav.push(MaterialPageRoute<void>(builder: (_) => const SealedScreen(host: '192.168.1.42')));
    await shot('authorized-adb-key');
  });
}
