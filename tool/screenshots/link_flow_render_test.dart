// Renders the companion's screens of the OpenDash Link flow (the engine of
// over-the-air updates, installed with OpenDash) in a 1080x2340 phone, light
// theme, for a UX walk-through. Lives outside test/, so `flutter test` does
// not run it. Run:
//   flutter test tool/screenshots/link_flow_render_test.dart
// PNGs land in build/screenshots/link.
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
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/link_engine.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/about_screen.dart';
import 'package:opendash_companion/ui/progress_screen.dart';
import 'package:opendash_companion/ui/theme.dart';
import 'package:opendash_companion/ui/update_alerts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/fake_adb.dart';

const phone = Size(1080, 2340);
const dpr = 2.625;
const out = 'build/screenshots/link';
const version = '0.6.0-beta.31';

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

Future<void> _loadFonts() async {
  Future<void> load(String family, String path) async {
    final bytes = File(path).readAsBytesSync();
    await (FontLoader(family)..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)))).load();
  }

  await load('Archivo', 'assets/fonts/Archivo-Variable.ttf');
  await load('monospace', 'assets/fonts/Archivo-Variable.ttf');
  final root = Platform.environment['FLUTTER_ROOT'];
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) await load('MaterialIcons', icons.path);
}

OpStep _step(String id, String label, StepState state, {String? detail, double? progress}) => OpStep(id, label)
  ..state = state
  ..detail = detail
  ..progress = progress;

/// The steps of an install of OpenDash from here, as far as [upTo], with the
/// OpenDash Link step in [link].
List<OpStep> _install(OpStep link, {required bool finished}) {
  final after = finished ? StepState.done : StepState.waiting;
  return [
    _step('download', 'Download $version', StepState.done),
    _step('verify', 'Check the signature', StepState.done),
    _step('screensaver', 'Turn off the screensaver', StepState.done),
    _step('helper', 'Install OpenDash Helper', StepState.done),
    link,
    _step('stop', 'Stop OpenDash', after),
    _step('install', 'Install OpenDash', after),
    _step('home', 'Make OpenDash the home screen', after),
    _step('link', 'Set up over-the-air updates', after),
    _step('launch', 'Start OpenDash', after),
  ];
}

void main() {
  testWidgets('render the OpenDash Link flow', timeout: Timeout.none, (t) async {
    await _loadFonts();
    t.view.physicalSize = phone;
    t.view.devicePixelRatio = dpr;
    t.view.padding = const FakeViewPadding(top: 24 * dpr, bottom: 16 * dpr);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    final tmp = Directory.systemTemp.createTempSync('shots');
    Directory(out).createSync(recursive: true);
    final key = GlobalKey();

    final status = ScooterStatus(
      isOlaHeadUnit: true,
      openDashVersion: version,
      openDashBuild: 59981,
      openDashIsHome: true,
      density: 240,
      otherApps: [
        const OtherApp(kOpenDashPackage, version, isOpenDash: true, signer: SignerCheck.genuine),
        const OtherApp(kHelperPackage, '1.0', isOpenDash: false, isHelper: true, signer: SignerCheck.genuine),
      ],
    );

    Future<void> show(Widget home, {OperationState? op, bool linkOn = true}) async {
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({'ack_version': kAckVersion, 'notify_asked': true, 'link_for_updates': linkOn});
      final prefs = Prefs(await SharedPreferences.getInstance());
      await t.pumpWidget(RepaintBoundary(
        key: key,
        child: ProviderScope(key: UniqueKey(), overrides: [
          prefsProvider.overrideWithValue(prefs),
          adbProvider.overrideWithValue(FakeAdb()),
          httpProvider.overrideWithValue(MockClient((_) async => http.Response('{}', 404))),
          appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/companion.log'))),
          reportsDirProvider.overrideWithValue(Directory('${tmp.path}/reports')),
          alertsPlatformProvider.overrideWithValue((
            allowed: () async => true,
            request: () async => (granted: true, prompted: true),
            openSettings: () async => true,
            schedule: () async {},
          )),
          connectionProvider.overrideWith(() => _Shown(ConnectionState(host: '192.168.1.42', outcome: ConnectOutcome.ok, status: status))),
          if (op != null) operationProvider.overrideWith(() => _Op(op)),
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
      final ex = t.takeException();
      // ignore: avoid_print
      print(ex == null ? '  $out/$name.png' : 'EXCEPTION $name: $ex');
    }

    // ---- 1. The rider's switch, in About.
    await show(const AboutScreen());
    final toggle = find.byKey(const ValueKey('about-link-for-updates'));
    if (toggle.evaluate().isNotEmpty) await t.ensureVisible(toggle);
    await shot('01-about-toggle');

    // ---- 2. Installing: OpenDash Link is being downloaded.
    const title = 'Installing OpenDash $version';
    await show(const ProgressScreen(),
        op: OperationState(title, _install(_step('link-engine', 'Install OpenDash Link', StepState.running, progress: 0.42), finished: false), running: true));
    await shot('02-install-link-downloading');

    // ---- 3. Done: installed for the first time.
    await show(const ProgressScreen(),
        op: OperationState(title, _install(_step('link-engine', 'Install OpenDash Link', StepState.done, detail: 'Installed OpenDash Link 0.1.0'), finished: true),
            running: false));
    await shot('03-install-done-link-installed');

    // ---- 4. Done: an update of OpenDash, the engine already current.
    await show(const ProgressScreen(),
        op: OperationState(title, _install(_step('link-engine', 'Install OpenDash Link', StepState.done, detail: 'OpenDash Link is up to date'), finished: true),
            running: false));
    await shot('04-install-done-link-current');

    // ---- 5. Done, but OpenDash Link could not be downloaded: a warning.
    await show(const ProgressScreen(),
        op: OperationState(title, _install(_step('link-engine', 'Install OpenDash Link', StepState.warning, detail: kLinkEngineDownloadFailed), finished: true),
            running: false));
    await shot('05-install-done-link-warning');

    // ---- 6. Done, the VPN could not be allowed.
    await show(const ProgressScreen(),
        op: OperationState(title, _install(_step('link-engine', 'Install OpenDash Link', StepState.warning, detail: kLinkEngineNoConsent), finished: true),
            running: false));
    await shot('06-install-done-vpn-warning');

  });
}
