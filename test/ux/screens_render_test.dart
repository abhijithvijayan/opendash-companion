// Every screen and important state of the app, pumped at small and large
// phones, at three text sizes, light and dark, against a scooter as it is
// shown rather than read. Fails on any overflow or layout error.
//
// PNGs for a look by eye:
//   flutter test test/ux/screens_render_test.dart --dart-define=UX_SHOTS=<dir>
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
import 'package:opendash_companion/ratings/theme_ratings.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/app_install.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/memory.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/scooter/projection_setup.dart';
import 'package:opendash_companion/state/auto_send.dart';
import 'package:opendash_companion/state/notices.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/state/theme_store.dart';
import 'package:opendash_companion/store/picture_import.dart';
import 'package:opendash_companion/ui/about_screen.dart';
import 'package:opendash_companion/ui/add_pictures.dart';
import 'package:opendash_companion/ui/apps_actions.dart' show ConnectAsk, ConnectFirstSheet;
import 'package:opendash_companion/ui/apps_screen.dart' show AppPage;
import 'package:opendash_companion/ui/ack_screen.dart';
import 'package:opendash_companion/ui/companion_home.dart';
import 'package:opendash_companion/ui/install_app.dart';
import 'package:opendash_companion/ui/make_theme_screen.dart';
import 'package:opendash_companion/ui/manual_key_screen.dart';
import 'package:opendash_companion/ui/open_pack_screen.dart';
import 'package:opendash_companion/ui/progress_screen.dart';
import 'package:opendash_companion/ui/projection_setup_screen.dart';
import 'package:opendash_companion/ui/required_update_screen.dart';
import 'package:opendash_companion/ui/restart_dialog.dart';
import 'package:opendash_companion/ui/scooter_preview_screen.dart';
import 'package:opendash_companion/ui/sealed_screen.dart';
import 'package:opendash_companion/ui/sources_screen.dart';
import 'package:opendash_companion/ui/theme.dart';
import 'package:opendash_companion/ui/update_alerts.dart';
import 'package:opendash_companion/ui/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fake_adb.dart';

const _shots = String.fromEnvironment('UX_SHOTS');

/// Photos for the picture-set screens, comma separated; the theme previews
/// when none are given.
const _setPhotoFiles = String.fromEnvironment('SET_PHOTOS');

List<FoundPicture> _setPhotos() => [
      for (final f in _setPhotoFiles.isEmpty
          ? ['assets/themes/ember.png', 'assets/themes/terrain.png', 'assets/themes/pulse.png']
          : _setPhotoFiles.split(','))
        (name: f.split('/').last, bytes: File(f).readAsBytesSync()),
    ];

Future<void> _settleChecks(WidgetTester t) async {
  for (var i = 0; i < 60; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 300));
    if (i > 3 && find.byKey(const ValueKey('photo-0')).evaluate().isNotEmpty && find.textContaining('Checking').evaluate().isEmpty) {
      return;
    }
  }
}
const _host = '192.168.1.42';
const _latestBuild = kOpenDashPackBuild + 40;

/// Logical phone sizes, from the smallest Android still sold to a large one.
const _sizes = [Size(320, 568), Size(360, 640), Size(393, 851), Size(412, 915)];
const _scales = [1.0, 1.3, 2.0];

final _release = Release(
  version: '0.6.0',
  build: _latestBuild,
  sha256: 'ab',
  apkUrl: 'https://dl/o.apk',
  apkName: 'opendash-0.6.0.apk',
  notes: '## What changed\n\n- Themes from your phone\n- A faster start',
);

OpenDashAccepts _accepts({int installed = _latestBuild, bool auto = false, bool? beta = false}) => OpenDashAccepts(
      auto: auto,
      installed: installed,
      skipped: 0,
      beta: beta,
      themeReceipts: 1,
      themeRatings: 2,
      ratingKey: 'k' * 64,
      usage: const {
        'payload': {'theme': 'classic'},
      },
    );

ScooterStatus _status({
  int? build = _latestBuild,
  String? version = '0.6.0',
  bool home = true,
  SignerCheck signer = SignerCheck.genuine,
  List<OtherApp> apps = const [],
  OpenDashAccepts? accepts,
  bool noAccepts = false,
  int? staged,
}) =>
    ScooterStatus(
      isOlaHeadUnit: true,
      openDashVersion: build == null ? null : version,
      openDashBuild: build,
      openDashIsHome: build != null && home,
      density: 240,
      otherApps: [
        if (build != null) OtherApp(kOpenDashPackage, version, isOpenDash: true, signer: signer),
        if (build != null) const OtherApp(kHelperPackage, '1.5', isOpenDash: false, isHelper: true, signer: SignerCheck.genuine),
        ...apps,
      ],
      accepts: build == null || noAccepts ? null : accepts ?? _accepts(installed: build),
      stagedBuild: staged,
    );

const _flag = <String, Object?>{
  'id': 'sample-mod',
  'name': 'Sample Mod',
  'reason': 'Not from OpenDash. It switches the scooter to service mode and takes over the home screen from OpenDash. '
      'Remove it unless you rely on it.',
  'packagePrefixes': ['com.example.'],
};

class _Shown extends ConnectionNotifier {
  _Shown(this.shown);
  final ConnectionState shown;
  @override
  ConnectionState build() => shown;
}

class _Op extends OperationNotifier {
  _Op(this.op);
  final OperationState op;
  @override
  OperationState? build() => op;
}

class _Ratings extends ThemeRatingsNotifier {
  _Ratings(this.shown);
  final ThemeRatingsState shown;
  @override
  ThemeRatingsState build() => shown;
}

class _Pairs extends RatingPairNotifier {
  _Pairs(this.shown);
  final Map<String, RatingPair> shown;
  @override
  Map<String, RatingPair> build() => shown;
}

ConnectionState _on(ScooterStatus s, {bool lost = false}) => ConnectionState(
      host: _host,
      outcome: lost ? ConnectOutcome.unreachable : ConnectOutcome.ok,
      status: s,
      error: lost ? "The scooter didn't answer." : null,
    );

OpStep _step(String id, String label, StepState state, {String? detail, double? progress}) => OpStep(id, label)
  ..state = state
  ..detail = detail
  ..progress = progress;

/// One screen in one state.
class _Case {
  const _Case(
    this.name,
    this.home, {
    this.conn,
    this.op,
    this.release = const ReleaseFound(_placeholder),
    this.prefs = const {},
    this.ratings,
    this.pair = RatingPair.paired,
    this.alertsOn = true,
    this.notices,
    this.adb,
    this.then,
  });
  final String name;
  final Widget Function() home;
  final ConnectionState? conn;
  final OperationState? op;
  final ReleaseCheck? release;
  final Map<String, Object> prefs;
  final ThemeRatingsState? ratings;
  final RatingPair? pair;
  final bool alertsOn;
  final List<CatalogNotice>? notices;

  /// The scooter's shell answers, where a screen reads it.
  final FakeAdb Function()? adb;

  /// Taps or opens something once the screen is up: a dialog, a sheet.
  final Future<void> Function(WidgetTester t)? then;
}

// Stands for [_release] in const defaults.
const _placeholder = Release(version: '', build: 0, sha256: '', apkUrl: '', apkName: '');

ReleaseCheck? _resolve(ReleaseCheck? r) => r is ReleaseFound && r.release.build == 0 ? ReleaseFound(_release) : r;

Future<void> _loadFonts() async {
  Future<void> load(String family, String path) async {
    final bytes = File(path).readAsBytesSync();
    await (FontLoader(family)..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)))).load();
  }

  await load('Archivo', 'assets/fonts/Archivo-Variable.ttf');
  await load('monospace', 'assets/fonts/Archivo-Variable.ttf');
  await load('Roboto', 'assets/fonts/Archivo-Variable.ttf');
  final root = Platform.environment['FLUTTER_ROOT'] ?? File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) await load('MaterialIcons', icons.path);
}

Future<void> _showDialogOf(WidgetTester t, Widget Function(BuildContext) builder, {bool sheet = false}) async {
  final context = t.element(find.byType(Scaffold).last);
  if (sheet) {
    showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: builder);
  } else {
    showDialog<void>(context: context, builder: builder);
  }
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> _tapText(WidgetTester t, String text) async {
  final f = find.text(text, skipOffstage: false).first;
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f, warnIfMissed: false);
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

/// Five apps over the line, with long names: the longest copy.
const _hogs = [
  MemoryHog('com.example.calendar.with.a.long.name', 1253434),
  MemoryHog('com.example.chrome.with.a.long.name', 614400),
  MemoryHog('com.example.third.app', 400000),
  MemoryHog('com.example.fourth.app', 300000),
  MemoryHog('com.example.fifth.app', 200000),
];

FakeAdb _lowMemoryAdb() => FakeAdb(answers: {
      'cat /proc/meminfo': 'MemTotal:        2867200 kB\nMemAvailable:     184320 kB\n',
      'timeout 15 dumpsys meminfo': 'Total PSS by process:\n'
          '${[for (final h in _hogs) '    ${h.kb}K: ${h.package} (pid 1)'].join('\n')}\n\n',
      'pm list packages -3': [for (final h in _hogs) 'package:${h.package}'].join('\n'),
    });

List<_Case> _cases() {
  final current = _status();
  final old = _status(build: 40000, version: '0.4.0', accepts: _accepts(installed: 40000));
  final none = _status(build: null);
  final flaggedApps = [
    const OtherApp('com.example.modtool.with.a.very.long.package.name', '1.6.0', isOpenDash: false, flag: _flag),
    const OtherApp('com.example.homeswap', '2.1.0', isOpenDash: false, flag: _flag),
    const OtherApp('org.example.trailnotes', '2.4.0', isOpenDash: false),
  ];
  final installOp = OperationState('Installing OpenDash 0.6.0', [
    _step('download', 'Download 0.6.0', StepState.done),
    _step('verify', 'Check the download', StepState.done),
    _step('install', 'Install on the scooter', StepState.running, progress: 0.42),
    _step('home', 'Make OpenDash the home screen', StepState.waiting),
    _step('launch', 'Start OpenDash', StepState.waiting),
  ], running: true);
  final doneOp = OperationState('Installing OpenDash 0.6.0', [
    _step('download', 'Download 0.6.0', StepState.done),
    _step('install', 'Install on the scooter', StepState.done),
    _step('launch', 'Start OpenDash', StepState.done),
  ], running: false, remindsOfUpdates: true);
  final failedOp = OperationState('Installing OpenDash 0.6.0', [
    _step('download', 'Download 0.6.0', StepState.failed,
        detail: "Couldn't download the release. Check the phone's internet connection and try again."),
    _step('install', 'Install on the scooter', StepState.waiting),
  ], running: false, manual: (url: 'https://github.com/x', hint: 'Already have the OpenDash APK on your phone? Choose it below.', canPickApk: true));
  final lostOp = OperationState('Sending Gta', [
    _step('send', 'Send to the scooter', StepState.failed, detail: kLostScooter),
  ], running: false);
  final trialOp = OperationState('Sending Midnight', [
    _step('send', 'Send to the scooter', StepState.done),
    _step('wait', 'Wait for OpenDash', StepState.done, detail: 'OpenDash accepted Midnight and started its 30-second trial.'),
  ], running: false, viewLivePreview: true, doneNote: 'Midnight is on the scooter.');
  final warnedOp = OperationState('Uninstalling OpenDash', [
    _step('uninstall', 'Uninstall OpenDash', StepState.done),
    _step('stock', 'Start the stock dashboard', StepState.warning, detail: "The stock dashboard didn't confirm it started. Check the scooter screen."),
  ], running: false);
  final cancelledOp = OperationState('Installing OpenDash 0.6.0', [
    _step('download', 'Download 0.6.0', StepState.cancelled),
  ], running: false, cancelled: true);
  final ratings = ThemeRatingsState(
    summaries: {'classic': const ThemeRatingSummary(average: 4.4, count: 128), 'apex': const ThemeRatingSummary(average: 3.9, count: 37)},
    rated: {'classic', 'apex', 'pulse', 'ember', 'cockpit'},
    votes: {'classic': 4},
  );
  final notice = CatalogNotice(
    id: 'opendash-0.6.0',
    kind: 'update',
    title: 'OpenDash 0.6.0 is out with a long title that wraps',
    body: 'The new release is ready for scooters on the Stable channel. Read what changed in its release notes.',
    order: 0,
    show: 'phone',
    action: const NoticeAction(type: 'link', label: 'Read more', url: 'https://github.com/abhijithvijayan/opendash/releases'),
  );

  final home = CompanionHome.new;
  return [
    _Case('ack', () => const AckScreen(), prefs: const {'ack_version': 0}),
    _Case('ack read-only', () => const AckScreen(readOnly: true)),
    _Case('connect', home, conn: const ConnectionState(), notices: [notice]),
    _Case('connect with recents', home, conn: const ConnectionState(), prefs: {
      'recents': jsonEncode([
        {'host': _host, 'build': _latestBuild},
        {'host': 'fe80::1234:5678:9abc:def0%wlan0', 'build': 0},
      ]),
    }),
    _Case('connect busy', home, conn: const ConnectionState(host: _host, busy: true, note: 'Setting up access to the scooter for the first time…')),
    _Case('connect unreachable', home,
        conn: const ConnectionState(host: _host, outcome: ConnectOutcome.unreachable, error: "The scooter didn't answer at that address.")),
    _Case('connect not ready', home,
        conn: const ConnectionState(host: _host, outcome: ConnectOutcome.busy, error: 'The scooter is still starting. Trying again in 5 s.')),
    _Case('connect offline release', home, conn: const ConnectionState(), release: const CheckFailed("Couldn't reach GitHub.")),
    _Case('scooter: no OpenDash', home, conn: _on(none)),
    _Case('scooter: no OpenDash, release lookup failed', home, conn: _on(none), release: const CheckFailed("Couldn't reach GitHub.")),
    _Case('scooter: no OpenDash, no release', home, conn: _on(none), release: const ReleaseMissing()),
    _Case('scooter: up to date', home, conn: _on(current)),
    _Case('scooter: not home', home, conn: _on(_status(home: false))),
    _Case('scooter: old OpenDash', home, conn: _on(old)),
    _Case('scooter: old OpenDash, sends itself', home, conn: _on(_status(build: 40000, version: '0.4.0', accepts: _accepts(installed: 40000, auto: true)))),
    _Case('scooter: update skipped', home, conn: _on(old), prefs: const {'skipped_opendash': _latestBuild}),
    _Case('scooter: update staged', home, conn: _on(_status(build: 40000, version: '0.4.0', staged: _latestBuild))),
    _Case('scooter: unofficial', home, conn: _on(_status(signer: SignerCheck.mismatch))),
    _Case('scooter: flagged apps', home, conn: _on(_status(apps: flaggedApps))),
    _Case('scooter: lost', home, conn: _on(current, lost: true)),
    _Case('scooter: not Ola', home, conn: const ConnectionState(host: _host, outcome: ConnectOutcome.ok, status: ScooterStatus(isOlaHeadUnit: false))),
    _Case('scooter: alerts off', home, conn: _on(current), alertsOn: false),
    _Case('scooter: sending in background', home,
        conn: _on(_status(build: 40000, version: '0.4.0', accepts: _accepts(installed: 40000, auto: true))),
        op: OperationState('Sending OpenDash 0.6.0 to the scooter', [
          _step('download', 'Download 0.6.0', StepState.running, progress: 0.42),
          _step('send', 'Send it to the scooter', StepState.waiting),
        ], running: true, background: true)),
    _Case('scooter: background send failed', home,
        conn: _on(old),
        op: OperationState('Sending OpenDash 0.6.0 to the scooter', [
          _step('send', 'Send it to the scooter', StepState.failed, detail: 'The scooter went to sleep.'),
        ], running: false, background: true)),
    _Case('apps: disconnected', home, conn: const ConnectionState(), prefs: {
      'recents': jsonEncode([{'host': _host, 'build': _latestBuild}]),
    }, then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-apps')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('apps: connected, flagged apps', home, conn: _on(_status(apps: flaggedApps)), then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-apps')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('apps: an app page', () => const AppPage(package: 'org.schabi.newpipe'), conn: _on(current)),
    _Case('apps: connect first', () => const Scaffold(
      body: ConnectFirstSheet(
        ask: ConnectAsk(
          title: 'Install OpenAuto',
          subtitle: '11 MB · checked and signed by OpenDash',
          purpose: 'to put it there',
          last: "OpenAuto installs, then you're back here",
        ),
      ),
    )),
    _Case('themes: disconnected', home, conn: const ConnectionState(), ratings: ratings, then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('themes: connected', home, conn: _on(current), ratings: ratings, then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('themes: connected, pairing', home, conn: _on(current), ratings: ratings, pair: RatingPair.failed, then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('themes: connected, theme picked', home, conn: _on(current), ratings: ratings, then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pump(const Duration(milliseconds: 400));
      final apex = find.byKey(const ValueKey('theme-apex'));
      if (apex.evaluate().isNotEmpty) {
        await t.ensureVisible(apex);
        await t.tap(apex);
        await t.pump();
      }
    }),
    _Case('themes: connected, rating linking', home, conn: _on(current), ratings: ratings, pair: RatingPair.pairing, then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('themes: connected, rating waiting for an unlock', home, conn: _on(current), ratings: ratings, pair: RatingPair.waiting, then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('themes: old OpenDash', home, conn: _on(_status(build: 30000, version: '0.3.9', noAccepts: true)), then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('themes: no OpenDash', home, conn: _on(none), then: (t) async {
      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('make theme', () => const MakeThemeScreen(), conn: _on(current)),
    _Case('make theme, disconnected', () => const MakeThemeScreen(), conn: const ConnectionState()),
    _Case('make theme, with a photo', () => MakeThemeScreen(initial: File('assets/themes/apex.png').readAsBytesSync()), conn: _on(current),
        then: (t) async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await t.pump(const Duration(milliseconds: 300));
      }
    }),
    _Case('make theme, a picture set', () => MakeThemeScreen(initialPictures: _setPhotos()), conn: _on(current),
        then: _settleChecks),
    _Case('make theme, a picture set, appearance', () => MakeThemeScreen(initialPictures: _setPhotos()), conn: _on(current),
        then: (t) async {
      await _settleChecks(t);
      await t.tap(find.byKey(const ValueKey('send-own')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('make theme, a picture set, review', () => MakeThemeScreen(initialPictures: _setPhotos()), conn: _on(current),
        then: (t) async {
      await _settleChecks(t);
      await t.tap(find.byKey(const ValueKey('send-own')));
      await t.pump(const Duration(milliseconds: 400));
      await t.scrollUntilVisible(find.byKey(const ValueKey('theme-name')), 200,
          scrollable: find.descendant(of: find.byKey(const ValueKey('theme-studio-step-1')), matching: find.byType(Scrollable)).first);
      await t.enterText(find.byKey(const ValueKey('theme-name')), 'Road trip');
      await _settleChecks(t);
      await t.tap(find.byKey(const ValueKey('send-own')));
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('make theme, add pictures', () => const MakeThemeScreen(), conn: _on(current), then: (t) async {
      (t.widget(find.byKey(const ValueKey('more-ways'))) as ButtonStyleButton).onPressed!();
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('make theme, from a link', () => const MakeThemeScreen(), conn: _on(current), then: (t) async {
      (t.widget(find.byKey(const ValueKey('more-ways'))) as ButtonStyleButton).onPressed!();
      await t.pump(const Duration(milliseconds: 400));
      (t.widget(find.byKey(const ValueKey('add-link'))) as ListTile).onTap!();
      await t.pump(const Duration(milliseconds: 400));
    }),
    _Case('choose pictures', () => ChoosePicturesScreen(
          listing: (pictures: _setPhotos(), note: 'Only the first 40 pictures are shown.'),
          room: 6,
        ), conn: _on(current), then: (t) async {
      await t.tap(find.byKey(const ValueKey('choose-1')));
      await t.pump(const Duration(milliseconds: 300));
    }),
    _Case('open pack, empty', () => const OpenPackScreen(), conn: _on(current)),
    _Case('open pack, file', () => OpenPackScreen(initial: File('test/fixtures/theme_packs/full.odtheme').readAsBytesSync()),
        conn: _on(current)),
    _Case('sources', () => const SourcesScreen(), conn: _on(current)),
    _Case('scooter preview', () => const ScooterPreviewScreen(), conn: _on(current)),
    _Case('scooter preview, disconnected', () => const ScooterPreviewScreen(), conn: const ConnectionState()),
    _Case('about', () => const AboutScreen(), conn: const ConnectionState()),
    _Case('about, connected', () => const AboutScreen(), conn: _on(current)),
    _Case('manual key', () => const ManualKeyScreen(host: _host),
        conn: const ConnectionState(host: _host, outcome: ConnectOutcome.unauthorized)),
    _Case('sealed', () => const SealedScreen(host: _host), conn: const ConnectionState(host: _host, outcome: ConnectOutcome.unauthorized)),
    _Case('required update', () => RequiredUpdateScreen(release: _release), conn: const ConnectionState()),
    _Case('progress: installing', () => const ProgressScreen(), conn: _on(none), op: installOp),
    _Case('progress: done', () => const ProgressScreen(), conn: _on(current), op: doneOp, alertsOn: false),
    _Case('progress: failed', () => const ProgressScreen(), conn: _on(none), op: failedOp),
    _Case('progress: lost the scooter', () => const ProgressScreen(), conn: _on(current), op: lostOp),
    _Case('progress: theme trial', () => const ProgressScreen(), conn: _on(current), op: trialOp),
    _Case('progress: done with a note', () => const ProgressScreen(), conn: _on(none), op: warnedOp),
    _Case('progress: stopped', () => const ProgressScreen(), conn: _on(none), op: cancelledOp),
    _Case('dialog: install', home, conn: _on(none), then: (t) => _tapText(t, 'Install OpenDash 0.6.0')),
    _Case('dialog: uninstall', home, conn: _on(current), then: (t) => _tapText(t, 'Uninstall OpenDash')),
    _Case('dialog: restart scooter', home, conn: _on(current), then: (t) => _tapText(t, 'Restart the scooter')),
    _Case('dialog: install from a file', home, conn: _on(none), then: (t) => _tapText(t, 'Install from a file')),
    _Case('dialog: what is new', home, conn: _on(old), then: (t) => _tapText(t, "What's new in 0.6.0")),
    _Case('dialog: restart countdown', home, conn: _on(current),
        then: (t) => _showDialogOf(t, (_) => RestartScooterDialog(check: Future.value(RestartCheck.unknown)))),
    _Case('dialog: restart low on memory', home, conn: _on(current),
        then: (t) => _showDialogOf(
            t,
            (_) => LowMemoryRestartDialog(
                  info: const MemInfo(totalMb: 2800, availableMb: 180),
                  hogs: Future.value(_hogs),
                ))),
    _Case('dialog: restart low on memory, one app', home, conn: _on(current),
        then: (t) => _showDialogOf(
            t,
            (_) => LowMemoryRestartDialog(
                  info: const MemInfo(totalMb: 2800, availableMb: 180),
                  hogs: Future.value(const [MemoryHog('com.example.longappname.with.many.parts', 1153434)]),
                ))),
    _Case('scooter: low on memory', home, conn: _on(current), adb: _lowMemoryAdb,
        then: (t) async => expect(find.text('Close 5 apps', skipOffstage: false), findsOneWidget)),
    _Case('dialog: confirm', home, conn: _on(current),
        then: (t) => _showDialogOf(
            t,
            (c) => AlertDialog(
                  title: const Text('Use Midnight on the scooter?'),
                  content: const Text('$kParkedWarning\n\nOpenDash restarts with Midnight.'),
                  actions: [TextButton(onPressed: () {}, child: const Text('Cancel')), TextButton(onPressed: () {}, child: const Text('Use Midnight'))],
                ))),
    _Case('sheet: install an app', home, conn: _on(current),
        then: (t) => _showDialogOf(
            t,
            (_) => AppInstallSheet(
                  info: ApkInfo(
                    packageName: 'org.example.trailnotes.with.a.long.name',
                    versionName: '2.4.0-beta.12+build.4456',
                    versionCode: 240,
                    certSha256: const ['9f2c4be1a07d3365c81e5a4f0b6d27e8c3a19f50d4b7e62a1c08f3d95e6b7a41'],
                    label: 'Trail Notes for Scooter Riders',
                    signerName: 'Example Developer',
                  ),
                  onScooter: '2.3.1',
                ),
            sheet: true)),
    _Case('sheet: app refused', home, conn: _on(current),
        then: (t) => _showDialogOf(t, (_) => AppRefusedSheet(title: refusalTitle(Refusal.flagged), message: flaggedMessage(_flag)), sheet: true)),
    _Case('update alerts card', () => const Scaffold(body: SingleChildScrollView(padding: EdgeInsets.all(20), child: UpdateAlertsCard()))),
    _Case('projection setup', () => ProjectionSetupScreen(offer: _projectionOffer())),
    _Case('projection setup, replacing both old copies', () => ProjectionSetupScreen(offer: _projectionOffer(old: true)),
        then: (t) async {
          await t.ensureVisible(find.byKey(const ValueKey('projection-both')));
          await t.pump();
          await t.tap(find.byKey(const ValueKey('projection-both')));
          await t.pump();
        }),
  ];
}

ProjectionOffer _projectionOffer({bool old = false}) {
  ProjectionApp app(String id, String name) => ProjectionApp(id: id, name: name, package: 'in.abhijithvijayan.opendash.$id', repo: 'x/$id', signer: 'a' * 64);
  Release release(String id) => Release(version: '1.0.0', build: 0, sha256: '', apkUrl: 'https://dl/$id.apk', apkName: '$id.apk');
  return ProjectionOffer(
    apps: [(app: app(kOpenAutoId, 'OpenAuto'), release: release('a')), (app: app(kOpenPlayId, 'OpenPlay'), release: release('p'))],
    old: old
        ? const [
            OldCopy(package: 'com.andrerinas.headunitrevived', name: 'Headunit Revived', forApp: kOpenAutoId),
            OldCopy(package: 'com.shihab.diplay', name: 'DiPlay', forApp: kOpenPlayId),
          ]
        : const [],
  );
}

MockClient _client() => MockClient((req) async => http.Response('', 404));

Future<List<String>> _pump(
  WidgetTester t,
  _Case c, {
  required Size size,
  required double scale,
  required Brightness brightness,
  GlobalKey? boundary,
  required Directory tmp,
}) async {
  t.view.physicalSize = size * 2;
  t.view.devicePixelRatio = 2;
  t.view.padding = const FakeViewPadding(top: 24 * 2, bottom: 16 * 2);
  t.platformDispatcher.textScaleFactorTestValue = scale;
  t.platformDispatcher.platformBrightnessTestValue = brightness;

  final errors = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (d) {
    // Where the widget that overflowed was made, when Flutter says.
    final at = RegExp(r'(lib/[\w/]+\.dart:\d+)').firstMatch(d.toString())?.group(1);
    errors.add('${d.exceptionAsString().split('\n').first}${at == null ? '' : ' ($at)'}');
  };
  try {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({'ack_version': kAckVersion, 'notify_asked': true, ...c.prefs});
    final prefs = Prefs(await SharedPreferences.getInstance());
    final release = _resolve(c.release);
    await t.pumpWidget(RepaintBoundary(
      key: boundary,
      child: ProviderScope(
        key: UniqueKey(),
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          adbProvider.overrideWithValue(c.adb?.call() ?? FakeAdb()),
          pauseProvider.overrideWithValue((d) async {}),
          publicKeyProvider.overrideWith((ref) async => 'QAAAAKEYQAAAAKEYQAAAAKEYQAAAAKEYQAAAAKEYQAAAAKEY opendash-companion'),
          httpProvider.overrideWithValue(_client()),
          appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/companion.log'))),
          reportsDirProvider.overrideWithValue(Directory('${tmp.path}/reports')),
          downloadDirProvider.overrideWithValue(Directory('${tmp.path}/downloads')),
          alertsPlatformProvider.overrideWithValue((
            allowed: () async => c.alertsOn,
            request: () async => (granted: true, prompted: true),
            openSettings: () async => true,
            schedule: () async {},
          )),
          if (c.conn != null) connectionProvider.overrideWith(() => _Shown(c.conn!)),
          if (c.op != null) operationProvider.overrideWith(() => _Op(c.op!)),
          openDashReleaseProvider.overrideWith((ref) async => release ?? const ReleaseMissing()),
          companionReleaseProvider.overrideWith((ref) async => const ReleaseMissing()),
          phoneNoticeQueueProvider.overrideWithValue(c.notices ?? const []),
          if (c.ratings != null) themeRatingsProvider.overrideWith(() => _Ratings(c.ratings!)),
          // A build with the rating address, so the card's own states show.
          if (c.ratings != null) themeRatingsEnabledProvider.overrideWithValue(true),
          if (c.pair != null) ratingPairProvider.overrideWith(() => _Pairs({'192.168.1.42': c.pair!})),
          scooterKeyProvider.overrideWithValue(c.conn?.status == null ? null : _host),
          autoSendDelayProvider.overrideWithValue(const Duration(seconds: 10)),
        ],
        child: MaterialApp(
          theme: lightTheme,
          darkTheme: darkTheme,
          debugShowCheckedModeBanner: false,
          home: c.home(),
        ),
      ),
    ));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    if (c.then != null) await c.then!(t);
    await t.pump(const Duration(milliseconds: 300));
    if (boundary != null) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump(const Duration(milliseconds: 200));
    }
    final pending = t.takeException();
    if (pending != null) errors.add('$pending'.split('\n').first);
  } finally {
    FlutterError.onError = previous;
  }
  return errors;
}

Future<void> _save(WidgetTester t, GlobalKey key, String name) async {
  final render = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final image = await render.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    Directory(_shots).createSync(recursive: true);
    File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

String _slug(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');

void main() {
  setUpAll(_loadFonts);

  for (final c in _cases()) {
    testWidgets('renders without overflow: ${c.name}', (t) async {
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      final tmp = Directory.systemTemp.createTempSync('ux');
      final failures = <String>[];
      final configs = [
        for (final size in _sizes)
          for (final scale in _scales) (size, scale, Brightness.light),
        // Light and dark share every size; one each for the colours.
        (_sizes[1], 1.0, Brightness.dark),
        (_sizes[0], 2.0, Brightness.dark),
        // Tall: every row of a long list laid out, not only the first screen.
        (Size(_sizes[0].width, 4000), 1.0, Brightness.light),
        (Size(_sizes[0].width, 4000), 2.0, Brightness.light),
        (Size(_sizes[1].width, 4000), 1.3, Brightness.light),
      ];
      for (final (size, scale, brightness) in configs) {
        final key = _shots.isEmpty ? null : GlobalKey();
        final label = '${size.width.toInt()}x${size.height.toInt()} @$scale ${brightness.name}';
        final errors = await _pump(t, c, size: size, scale: scale, brightness: brightness, boundary: key, tmp: tmp);
        for (final e in errors.toSet()) {
          failures.add('$label: $e');
        }
        if (key != null && (size.height == 4000 || (size == _sizes[1] && scale == 1.0))) {
          await _save(t, key, '${_slug(c.name)}-${size.width.toInt()}x${size.height.toInt()}-${scale}x-${brightness.name}');
        }
      }
      await t.pumpWidget(const SizedBox());
      expect(failures, isEmpty, reason: failures.join('\n'));
    });
  }
}
