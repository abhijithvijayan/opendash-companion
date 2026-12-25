// Renders the README's screenshots of the scooter flow against a fake
// scooter at 192.168.1.42, in a 1080x2340 phone, light theme. Lives outside
// test/, so `flutter test` does not run it. Run:
//   flutter test tool/screenshots/render_test.dart \
//     --dart-define=COMPANION_VERSION=0.3.0-beta.1 --dart-define=COMPANION_BUILD=8
// PNGs land in build/screenshots at full size; scale them to 554x1200 for
// screenshots/ (magick build/screenshots/x.png -resize 554x1200 screenshots/x.png).
// SHOT_OPENDASH (an environment variable) is the OpenDash version shown,
// 0.5.0 unless set; its build comes from ../opendash/scripts/build-number.sh.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' hide ConnectionState, StepState;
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
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/ui/required_update_screen.dart';
import 'package:opendash_companion/ui/connect_screen.dart';
import 'package:opendash_companion/ui/install_app.dart';
import 'package:opendash_companion/ui/scooter_screen.dart';
import 'package:opendash_companion/scooter/app_install.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/state/notices.dart';
import 'package:opendash_companion/ui/theme.dart';
import 'package:opendash_companion/ui/update_alerts.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/state/auto_send.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/fake_adb.dart';

const phone = Size(1080, 2340);
const dpr = 2.625;
const out = 'build/screenshots';
final version = Platform.environment['SHOT_OPENDASH'] ?? '0.5.0';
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
        '-rw-rw---- 1 10123 10123 5242880 2026-11-27 16:45 raw-2026-11-27.jsonl',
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

/// Android's notification switch: off until asked, then what the rider
/// answers ([grant]).
AlertsPlatform _alerts({required bool grant, bool on = false}) {
  var allowed = on;
  return (
    allowed: () async => allowed,
    request: () async => (granted: allowed = grant, prompted: true),
    openSettings: () async => true,
    schedule: () async {},
  );
}

/// A connection shown as [state], with nothing read from the scooter.
class _Shown extends ConnectionNotifier {
  _Shown(this.state0);
  final ConnectionState state0;
  @override
  ConnectionState build() => state0;
}

class _Op extends OperationNotifier {
  _Op(this.op);
  final OperationState op;
  @override
  OperationState? build() => op;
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
        alertsPlatformProvider.overrideWithValue(_alerts(grant: true)),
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
      await t.dragUntilVisible(find.byKey(const ValueKey('about-community')), find.byType(Scrollable).first, const Offset(0, -120));
      await settle();
      await Scrollable.ensureVisible(t.element(find.byKey(const ValueKey('about-community'))), alignment: 0.25);
      await settle();
      await shot('about-community');
      await t.pageBack();
      await settle();
    }

    await t.enterText(find.byType(TextField), '192.168.1.42');
    await t.tap(find.text('Connect'));
    await settle();
    expect(find.byKey(const ValueKey('scooter-header')), findsOneWidget);
    await shot('scooter');
    await t.scrollUntilVisible(find.text('Release channel'), 300, scrollable: find.byType(Scrollable).first);
    await t.drag(find.byType(Scrollable).first, const Offset(0, -120));
    await shot('release-channel');
    await t.drag(find.byType(Scrollable).first, const Offset(0, 4000));
    await settle();

    // The dialog's own button would start a real download; this closes it
    // and runs the same steps, each taking a moment instead.
    // Below the theme picker, which grew with the themes now on stable.
    await t.scrollUntilVisible(find.text('Install OpenDash $version'), 300, scrollable: find.byType(Scrollable).first);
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
    ], remindsOfUpdates: real.remindsOfUpdates);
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
    await t.drag(find.byType(Scrollable).first, const Offset(0, 4000));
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
    // A sheet, not a page: it has no back button.
    nav.pop();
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

  // The warnings and asks, one screen each, against a scooter as it is
  // shown rather than read: an unofficial OpenDash, flagged apps beside
  // OpenDash Helper, update alerts still off, and a companion too old.
  testWidgets('render the alert screenshots', timeout: Timeout.none, (t) async {
    await _loadFonts();
    t.view.physicalSize = phone;
    t.view.devicePixelRatio = dpr;
    t.view.padding = const FakeViewPadding(top: 24 * dpr, bottom: 16 * dpr);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    Directory(out).createSync(recursive: true);
    final tmp = Directory.systemTemp.createTempSync('shots');
    final key = GlobalKey();

    // A sample flagged entry for the screenshots only; the real list is not shown.
    const flagged = <String, Object?>{
      'id': 'sample-mod',
      'name': 'Sample Mod',
      'reason': 'Not from OpenDash. It switches the scooter to service mode and takes over the home screen from OpenDash. '
          'Remove it unless you rely on it.',
      'leavesChanged': 'Removing it does not undo service mode: the scooter stays in it.',
      'packagePrefixes': ['com.example.'],
    };
    ScooterStatus scooter({required bool official, List<OtherApp> apps = const []}) => ScooterStatus(
          isOlaHeadUnit: true,
          openDashVersion: version,
          openDashBuild: build,
          openDashIsHome: true,
          density: 240,
          otherApps: [
            OtherApp(kOpenDashPackage, version, isOpenDash: true, signer: official ? SignerCheck.genuine : SignerCheck.mismatch),
            ...apps,
          ],
        );

    Future<void> show(Widget home,
        {ScooterStatus? status, ConnectionState? conn, List<CatalogNotice>? notices, bool alertsOn = true, OperationState? op}) async {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({'ack_version': kAckVersion, 'notify_asked': true});
      final prefs = Prefs(await SharedPreferences.getInstance());
      await t.pumpWidget(RepaintBoundary(
        key: key,
        child: ProviderScope(key: UniqueKey(), overrides: [
          prefsProvider.overrideWithValue(prefs),
          adbProvider.overrideWithValue(_Scooter()),
          httpProvider.overrideWithValue(_github()),
          appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/companion.log'))),
          reportsDirProvider.overrideWithValue(Directory('${tmp.path}/reports')),
          alertsPlatformProvider.overrideWithValue(_alerts(grant: false, on: alertsOn)),
          connectionProvider.overrideWith(
              () => _Shown(conn ?? ConnectionState(host: '192.168.1.42', outcome: ConnectOutcome.ok, status: status))),
          if (notices != null) phoneNoticeQueueProvider.overrideWithValue(notices),
          if (op != null) operationProvider.overrideWith(() => _Op(op)),
          autoSendDelayProvider.overrideWithValue(const Duration(seconds: 10)),
        ], child: MaterialApp(theme: lightTheme, debugShowCheckedModeBanner: false, home: home)),
      ));
    }

    Future<void> shot(String name) async {
      for (var i = 0; i < 3; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await t.pump(const Duration(milliseconds: 500));
      }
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

    await show(const ScooterScreen(), status: scooter(official: false));
    await shot('unofficial-opendash');

    await show(const ScooterScreen(), status: scooter(official: true), alertsOn: false);
    await shot('update-alerts');

    await show(
      const ScooterScreen(),
      status: scooter(official: true, apps: [
        const OtherApp(kHelperPackage, '1.0', isOpenDash: false, isHelper: true, signer: SignerCheck.genuine),
        const OtherApp('com.example.modtool', '1.6.0', isOpenDash: false, flag: flagged),
        const OtherApp('com.example.homeswap', '2.1.0', isOpenDash: false, flag: flagged),
      ]),
    );
    // From the warning down to OpenDash Helper.
    final warning = find.text('OpenDash warns about 2 apps here');
    await t.scrollUntilVisible(warning, 300, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(warning);
    await shot('flagged-apps');

    // The update card: an older OpenDash on the scooter, the release out.
    ScooterStatus older({bool auto = false, int? staged}) => ScooterStatus(
          isOlaHeadUnit: true,
          openDashVersion: '0.4.0',
          openDashBuild: 40000,
          openDashIsHome: true,
          density: 240,
          otherApps: [const OtherApp(kOpenDashPackage, '0.4.0', isOpenDash: true, signer: SignerCheck.genuine)],
          accepts: OpenDashAccepts(auto: auto, installed: 40000, skipped: 0, beta: false),
          stagedBuild: staged,
        );
    await show(const ScooterScreen(), status: older());
    await shot('update-offered');
    await show(const ScooterScreen(), status: older(auto: true));
    await t.pump(const Duration(seconds: 2));
    await shot('update-countdown');
    final download = OpStep('download', 'Download $version')
      ..state = StepState.running
      ..progress = 0.42;
    await show(const ScooterScreen(),
        status: older(auto: true),
        op: OperationState('Sending OpenDash $version to the scooter', [download, OpStep('send', 'Send it to the scooter')],
            running: true, background: true));
    await shot('update-sending');
    await show(const ScooterScreen(), status: older(auto: true, staged: build));
    await shot('update-staged');

    final done = OpStep('launch', 'Start OpenDash')..state = StepState.done;
    await show(const ProgressScreen(),
        status: scooter(official: true),
        alertsOn: false,
        op: OperationState('Installing OpenDash $version', [done], running: false, remindsOfUpdates: true));
    await shot('install-update-alerts');

    await show(
      RequiredUpdateScreen(
          release: Release(version: '0.5.0', build: 200, minBuild: 150, sha256: '', apkUrl: '', apkName: 'opendash-companion-0.5.0.apk')),
      status: scooter(official: true),
    );
    await shot('required-update');

    // Connect, when the scooter didn't answer.
    await show(const ConnectScreen(), conn: const ConnectionState(host: '192.168.1.42', outcome: ConnectOutcome.unreachable));
    await shot('connect-trouble');

    // A notice from the catalogue, at the top of Connect.
    await show(const ConnectScreen(), conn: const ConnectionState(), notices: const [
      CatalogNotice(
        id: 'opendash-0.6.0-beta.7',
        kind: 'update',
        title: 'OpenDash 0.6.0-beta.7 is out',
        body: 'The new beta is ready for scooters on the Beta channel. Read what changed in its release notes.',
        order: 0,
        show: 'phone',
        action: NoticeAction(type: 'link', label: 'Read more', url: 'https://github.com/abhijithvijayan/opendash/releases'),
      ),
    ]);
    await shot('phone-notice');

    // The community's own notice, as the catalogue words it.
    await show(const ConnectScreen(), conn: const ConnectionState(), notices: const [
      CatalogNotice(
        id: 'community-telegram',
        kind: 'info',
        title: 'Join the OpenDash community',
        body: 'Riders, beta testers and the people who build OpenDash are on Telegram. Ask for help, share your theme, hear about updates first.',
        order: 0,
        show: 'both',
        action: NoticeAction(type: 'link', label: 'Open Telegram', url: 'https://t.me/opendash_official'),
      ),
    ]);
    await shot('community-notice');

    // Install an app: the one sheet before an install, and a refusal.
    Future<void> sheet(Widget child) async {
      await show(const ScooterScreen(), status: scooter(official: true));
      await t.pump();
      showModalBottomSheet<void>(
          context: t.element(find.byType(ScooterScreen)), showDragHandle: true, isScrollControlled: true, builder: (_) => child);
    }

    await sheet(AppInstallSheet(
      info: ApkInfo(
        packageName: 'org.example.trailnotes',
        versionName: '2.4.0',
        versionCode: 240,
        certSha256: const ['9f2c4be1a07d3365c81e5a4f0b6d27e8c3a19f50d4b7e62a1c08f3d95e6b7a41'],
        label: 'Trail Notes',
        signerName: 'Example Developer',
      ),
      onScooter: '2.3.1',
    ));
    await shot('install-app');
    await sheet(AppRefusedSheet(title: refusalTitle(Refusal.flagged), message: flaggedMessage(flagged)));
    await shot('install-app-refused');
    // Whatever a screen left counting is let run out before the tree goes.
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(minutes: 2));
  });
}
