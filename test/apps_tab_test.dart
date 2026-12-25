import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/scooter/apps_sections.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_bundled.g.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/projection_setup.dart';
import 'package:opendash_companion/state/apps.dart';
import 'package:opendash_companion/state/official_build.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/apps_actions.dart';
import 'package:opendash_companion/ui/apps_screen.dart';
import 'package:opendash_companion/ui/scooter_screen.dart' show AppsCard;

import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

const _auto = 'in.abhijithvijayan.opendash.auto';
const _play = 'in.abhijithvijayan.opendash.play';

Release _r(String version, {String notes = '', int size = 0}) =>
    Release(version: version, build: 0, sha256: '', apkUrl: 'https://dl/x.apk', apkName: 'x.apk', notes: notes, size: size);

/// What the scooter lists, as [readStatus] would make it.
OtherApp _app(String pkg, String version, {SignerCheck? signer, Map<String, Object?>? flag}) =>
    OtherApp(pkg, version, isOpenDash: false, signer: signer, flag: flag);

AppsSections _sections({List<OtherApp>? installed, Map<String, Release> found = const {}, bool offers = true, int build = 60000, bool beta = false}) =>
    buildAppsSections(
      offered: CompanionCatalog.offeredApps(build, beta: beta),
      entries: CompanionCatalog.entries,
      installed: installed,
      found: found,
      offers: offers,
    );

Map<String, Object?> _gh(String tag, String asset, {String body = '', int size = 11000000}) => {
  'tag_name': tag,
  'name': tag,
  'prerelease': false,
  'draft': false,
  'html_url': 'https://github.com/x/y/releases/tag/$tag',
  'body': body,
  'assets': [
    {'name': asset, 'browser_download_url': 'https://github.com/dl/$asset', 'id': 7, 'size': size},
  ],
};

void main() {
  setUp(() => CompanionCatalog.useBundledForTest(kBundledCatalogJson));
  tearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));

  test('a phone that has seen no scooter browses as the newest OpenDash release', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Prefs(await SharedPreferences.getInstance());
    final c = ProviderContainer(overrides: [
      prefsProvider.overrideWithValue(prefs),
      openDashReleaseProvider.overrideWith((ref) async => ReleaseFound(Release(
          version: '0.6.4', build: 60400, sha256: '', apkUrl: 'https://dl/o.apk', apkName: 'o.apk'))),
    ]);
    addTearDown(c.dispose);
    await c.read(openDashReleaseProvider.future);
    final ids = {for (final a in [...c.read(appsSectionsProvider).fromOpenDash, ...c.read(appsSectionsProvider).more]) a.id};
    expect(ids, containsAll(['openauto', 'openplay', 'firefox-focus', 'google-maps', 'waze', 'maps']));
  });

  group('while an app is still being checked', () {
    OtherApp pending(String pkg, String version) => OtherApp(pkg, version, isOpenDash: false, checking: true, known: knownApps[pkg]);

    test('it is on the scooter, with no update offered until its signer is known', () {
      final found = {'openauto': _r('99.0.0')};
      final before = _sections(installed: [pending(_auto, '1.0.0')], found: found);
      expect(before.checking, isTrue);
      expect(before.onScooter.single.package, _auto);
      expect(before.updates, isEmpty);
      final genuine = _sections(installed: [_app(_auto, '1.0.0', signer: SignerCheck.genuine)], found: found);
      expect(genuine.checking, isFalse);
      expect(genuine.updates.single.app.id, 'openauto');
    });

    test('an app flagged by name or pulled is warned about at once', () {
      final flagged = OtherApp('x.y', '1', isOpenDash: false, checking: true, flag: const {'id': 'f', 'reason': 'r'});
      expect(_sections(installed: [flagged]).needsYou.single.kind, NeedsKind.flagged);
      final pulled = knownApps.entries.firstWhere((e) => e.value.revoked).key;
      expect(_sections(installed: [pending(pulled, '1')]).needsYou.single.kind, NeedsKind.revoked);
    });

    testWidgets('its row says so, and never "Checked by OpenDash"', (t) async {
      await pumpApp(t, prefs: {'ack_version': kAckVersion}, extra: [
        appsSectionsProvider.overrideWithValue(_sections(installed: [pending(_auto, '1.0.0')])),
      ]);
      await t.tap(find.byKey(const ValueKey('tab-apps')));
      await t.pumpAndSettle();
      final row = find.byKey(const ValueKey('checking-$_auto'));
      await t.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
      expect(row, findsOneWidget);
      expect(find.textContaining('up to date'), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('other-app-$_auto')), matching: find.textContaining('Checked by OpenDash')), findsNothing);
      await t.tap(row);
      await t.pumpAndSettle();
      expect(find.text(kNotCheckedYet), findsOneWidget);
      expect(find.textContaining('Checked by OpenDash'), findsNothing);
    });
  });

  group('sections', () {
    test("not connected: OpenDash's own apps apart from the rest, nothing hidden, pulled or for a newer OpenDash", () {
      final s = _sections();
      expect(s.connected, isFalse);
      expect([for (final a in s.fromOpenDash) a.id], ['openauto', 'openplay']);
      expect(s.fromOpenDash.every((a) => a.fromOpenDash), isTrue);
      final more = [for (final a in s.more) a.id];
      expect(more, containsAllInOrder(['firefox-focus', 'maps', 'google-maps', 'newpipe']));
      for (final gone in ['android-auto', 'carplay', 'brave', 'browser', 'ota-shield']) {
        expect(more, isNot(contains(gone)), reason: '$gone is hidden or pulled');
      }
      expect(s.updates, isEmpty);
      expect(s.needsYou, isEmpty);
      expect(_sections(build: 50000).more.map((a) => a.id), isNot(contains('firefox-focus')), reason: 'asks for a newer OpenDash');
    });

    test('what each offers: install, a how-to page, or Apps on the scooter', () {
      final s = _sections();
      CatalogApp byId(String id) => [...s.fromOpenDash, ...s.more].firstWhere((a) => a.id == id);
      expect(byId('openauto').action, AppAction.install);
      expect(byId('newpipe').action, AppAction.install);
      expect(byId('google-maps').action, AppAction.howTo);
      expect(byId('google-maps').howTo, startsWith('https://'));
      expect(byId('firefox-focus').action, AppAction.install, reason: "Mozilla's archive is read as GitHub is");
      expect(byId('openauto').name, 'OpenAuto');
      expect(byId('openauto').tile, 'Android Auto');
    });

    test("a source this phone can't read: installed from Apps on the scooter, never offered as an update", () {
      final focus = CompanionCatalog.entries['org.mozilla.focus']!;
      final codeberg = {...focus, 'id': 'shield', 'package': 'org.example.shield', 'releaseUrl': 'https://codeberg.org/x/shield/releases'};
      final s = buildAppsSections(
        offered: [codeberg],
        entries: {'org.example.shield': codeberg},
        installed: [_app('org.example.shield', '1.0', signer: SignerCheck.genuine)],
        found: {'shield': _r('2.0')},
        offers: true,
      );
      expect(s.updates, isEmpty);
      final offered = buildAppsSections(offered: [codeberg], entries: {'org.example.shield': codeberg}, installed: null, found: const {}, offers: true);
      expect(offered.more.single.installable, isNull);
      expect(offered.more.single.action, AppAction.inOpenDash);
    });

    test("Focus: updated when Mozilla's archive has a newer version than the scooter's", () {
      List<String> updates(String installed, String found) => [
        for (final u in _sections(installed: [_app('org.mozilla.focus', installed, signer: SignerCheck.genuine)], found: {'firefox-focus': _r(found)}).updates)
          '${u.app.id} ${u.from} → ${u.release.version}',
      ];
      expect(updates('161.0', '162.0.2'), ['firefox-focus 161.0 → 162.0.2']);
      expect(updates('162.0.2', '162.0.2'), isEmpty);
      expect(updates('163.0', '162.0.2'), isEmpty);
    });

    test('connected: what is installed is not offered, an update is found by version, a copy signed by someone else gets none', () {
      final s = _sections(
        installed: [
          const OtherApp(kOpenDashPackage, '0.6.4', isOpenDash: true, signer: SignerCheck.genuine),
          _app(_auto, '0.1.0', signer: SignerCheck.genuine),
          _app(_play, '0.2.0', signer: SignerCheck.genuine),
          _app('org.schabi.newpipe', '0.27.0', signer: SignerCheck.mismatch),
        ],
        found: {'openauto': _r('0.2.1', notes: '## New\n- Connects to your phone by itself\n'), 'openplay': _r('0.2.0'), 'newpipe': _r('0.28.0')},
      );
      expect(s.connected, isTrue);
      expect(s.fromOpenDash, isEmpty);
      expect(s.more.map((a) => a.id), isNot(contains('newpipe')));
      expect([for (final u in s.updates) u.app.id], ['openauto']);
      expect(s.updates.single.from, '0.1.0');
      expect(s.updates.single.whatsNew, 'Connects to your phone by itself');
      expect([for (final n in s.needsYou) (n.app.package, n.kind)], [('org.schabi.newpipe', NeedsKind.untrusted)]);
      expect(s.onScooter.map((a) => a.package), [_auto, _play], reason: 'OpenDash itself is never listed');
      expect(s.installed, 3);
      expect(s.notTrusted, 1);
    });

    test('needs you: flagged, pulled and replaced apps; the replaced one names what replaces it', () {
      final flag = CompanionCatalog.flagged.firstWhere((f) => f['id'] == 's1mods');
      final s = _sections(installed: [
        _app('com.asjohn720.openplay', '1', flag: flag),
        _app('com.hxmst.otablocker', '1.0.0', signer: SignerCheck.genuine),
        _app('com.shihab.diplay', '0.9', signer: SignerCheck.genuine),
        _app('org.example.notes', '1'),
      ]);
      expect([for (final n in s.needsYou) (n.app.package, n.kind)], [
        ('com.asjohn720.openplay', NeedsKind.flagged),
        ('com.hxmst.otablocker', NeedsKind.revoked),
        ('com.shihab.diplay', NeedsKind.replaced),
      ]);
      expect(s.needsYou.last.by, 'OpenPlay');
      expect(s.notTrusted, 2, reason: 'replaced is not untrusted');
      expect(s.onScooter.single.package, 'org.example.notes');
    });

    test("an update is never one OpenDash holds, nor for an app it doesn't know", () {
      final s = _sections(
        installed: [_app('org.example.notes', '1.0'), _app(_auto, '0.2.1', signer: SignerCheck.genuine)],
        found: {'openauto': _r('0.2.1')},
      );
      expect(s.updates, isEmpty, reason: 'same version');
    });

    test('withheld in a copy signed by another key: no catalogue sections or updates, warnings kept', () {
      final flag = CompanionCatalog.flagged.firstWhere((f) => f['id'] == 's1mods');
      final s = _sections(
        offers: false,
        installed: [_app('com.asjohn720.openplay', '1', flag: flag), _app(_auto, '0.1.0', signer: SignerCheck.genuine)],
        found: {'openauto': _r('0.2.1')},
      );
      expect(s.offers, isFalse);
      expect(s.fromOpenDash, isEmpty);
      expect(s.more, isEmpty);
      expect(s.updates, isEmpty);
      expect(s.needsYou.single.kind, NeedsKind.flagged);
    });

    test("OpenDash's parts are never removable", () {
      expect(removable(const OtherApp(kHelperPackage, '1', isOpenDash: false, isHelper: true)), isFalse);
      expect(removable(_app(kLinkEnginePackage, '1')), isFalse);
      expect(removable(_app('org.example.notes', '1')), isTrue);
    });

    test("what's new: the first plain line, shortened", () {
      expect(whatsNewLine('## What\'s Changed\n\n* **Wi-Fi Direct**, nothing to type by @x in [#3](https://x)\n'), 'Wi-Fi Direct, nothing to type by @x in #3');
      expect(whatsNewLine('**Full Changelog**: https://github.com/x'), isNull);
      expect(whatsNewLine(''), isNull);
      expect(whatsNewLine('a' * 100)!.length, 80);
      expect(sizeText(11400000), '11 MB');
      expect(sizeText(0), isNull);
    });

    test('the log line names the app by its catalogue id and how it ended', () async {
      final ok = Operation('x', [(OpStep('download-openauto', 'd'), (s, c) async {}), (OpStep('install-openauto', 'i'), (s, c) async {})]);
      await ok.run().last;
      expect(describeAppsOutcome('install', 'openauto', ok), 'apps: install openauto ok');
      final bad = Operation('x', [(OpStep('download-openauto', 'd'), (s, c) async => throw const StepError('no'))]);
      await bad.run().last;
      expect(describeAppsOutcome('update', 'openauto', bad), 'apps: update openauto failed at download');
      expect(removalLabel(_app('org.example.notes', '1'), CompanionCatalog.entries), 'an unlisted app');
      expect(removalLabel(_app('org.schabi.newpipe', '1'), CompanionCatalog.entries), 'newpipe');
    });
  });

  group('any catalogue app installs as the projection apps do', () {
    test('its signer, asset, ABI build, title and holds', () {
      final e = CompanionCatalog.entries['org.breezyweather']!;
      final app = installableApp(e)!;
      expect(app.signer, '29d435f70aa9aec3c1faff7f7ffa6e15785088d87f06ecfcab9c3cc62dc269d8');
      Map<String, Object?> gh(String tag, List<String> names, {String title = ''}) => {
        'tag_name': tag,
        'name': title.isEmpty ? tag : title,
        'assets': [for (final n in names) {'name': n, 'browser_download_url': 'https://github.com/dl/$n', 'size': 5}],
      };
      final names = ['breezy-weather-v6.2.2_standard.apk', 'breezy-weather-arm64-v8a-v6.2.2_standard.apk'];
      expect(pickRelease(app, gh('v6.2.2', names))!.apkUrl, endsWith(names[0]));
      expect(pickRelease(app, gh('v6.2.2', names), abis: ['arm64-v8a', 'armeabi-v7a'])!.apkUrl, endsWith(names[1]));
      expect(pickRelease(app, gh('v6.2.2', names))!.size, 5);
      final held = installableApp({...e, 'skipVersions': ['6.2.2']})!;
      expect(pickRelease(held, gh('v6.2.2', names)), isNull);
      final titled = installableApp({...e, 'releaseTitle': r'^Release v'})!;
      expect(pickRelease(titled, gh('v6.2.2', names, title: 'Nightly')), isNull);
      expect(pickRelease(titled, gh('v6.2.2', names, title: 'Release v6.2.2')), isNotNull);
      // Organic Maps tags full releases with a dash; a labelled beta stays out.
      expect(pickRelease(app, gh('2026.12.23-1-android', names)), isNotNull);
      expect(pickRelease(app, gh('v6.3.0-beta.1', names)), isNull);
      final focus = installableApp(CompanionCatalog.entries['org.mozilla.focus']!)!;
      expect(focus.host, ReleaseHost.mozillaArchive);
      expect(focus.repo, 'focus');
      expect(focus.signer, '6203a473be36d64ee37f87fa500edbc79eab930610ab9b9fa4ca7d5c1f1b4ffc');
      expect(installableApp({...CompanionCatalog.entries['org.mozilla.focus']!, 'releaseUrl': 'https://codeberg.org/x/y/releases'}), isNull,
          reason: 'Codeberg is not read here');
      expect(installableApp(CompanionCatalog.entries['com.andrerinas.headunitrevived']!), isNull, reason: 'hidden');
      expect(installableApp(CompanionCatalog.entries['com.andrerinas.headunitrevived']!, hidden: true), isNotNull, reason: 'kept for updates');
    });

    test('the copies an app replaces, for any app', () {
      final old = replacedCopies(CompanionCatalog.current.apps, {'com.brave.browser', 'com.shihab.diplay', 'org.example.notes'});
      expect([for (final o in old) (o.package, o.forApp)], [('com.shihab.diplay', 'openplay'), ('com.brave.browser', 'firefox-focus')]);
      expect(replacedCopies(CompanionCatalog.current.apps, {'com.brave.browser', 'com.shihab.diplay'}, forIds: {'openplay'}).single.package,
          'com.shihab.diplay');
    });
  });

  group('on screen', () {
    void tall(WidgetTester t) {
      t.view.physicalSize = const Size(800, 3200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    final prefs = {
      'ack_version': kAckVersion,
      'notify_asked': true,
      'recents': jsonEncode([{'host': '10.1.1.5', 'build': 60000}]),
    };

    Map<String, String> scooter({String list = ''}) => {
      'pm path com.olaelectric.hmiclient': 'package:/x.apk',
      'pm list packages -3': 'package:$kOpenDashPackage\n$list',
      'dumpsys package $_auto': '    versionCode=1 minSdk=29\n    versionName=0.1.0\n',
      'dumpsys package com.shihab.diplay': '    versionName=0.9\n',
      'dumpsys package com.asjohn720.openplay': '    versionName=1.0\n',
      // Last: it is the start of OpenDash's own apps' names too.
      'dumpsys package $kOpenDashPackage': '    versionCode=60000 minSdk=29\n    versionName=0.6.4\n',
    };

    MockClient github({List<String>? fetched}) => MockClient((req) async {
      final u = req.url.toString();
      fetched?.add(u);
      if (u.startsWith('https://api.github.com/repos/abhijithvijayan/opendash-auto/releases')) {
        return http.Response(jsonEncode([_gh('v0.2.1', 'opendash-auto-0.2.1.apk', body: '- Connects to your phone by itself')]), 200);
      }
      if (u == 'https://github.com/dl/opendash-auto-0.2.1.apk') return http.Response.bytes(List.filled(64, 1), 200);
      if (u == 'https://archive.mozilla.org/pub/focus/releases/') {
        return http.Response('<a href="/pub/focus/releases/162.0.2/">162.0.2/</a><a href="/pub/focus/releases/163.0b7/">163.0b7/</a>', 200);
      }
      if (req.method == 'HEAD' && u.startsWith('https://archive.mozilla.org/pub/focus/releases/162.0.2/android/')) {
        return http.Response('', 200, headers: {'content-length': '107000000'});
      }
      return http.Response('', 404);
    });

    Future<ApkInfo?> inspect(String path) async =>
        ApkInfo(packageName: _auto, versionName: '0.2.1', versionCode: 2, certSha256: const [kOpenDashCertSha256]);

    Future<void> appsTab(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('tab-apps')));
      await t.pumpAndSettle();
    }

    Future<void> connect(WidgetTester t) async {
      await t.enterText(find.byType(TextField), '10.1.1.5');
      await t.tap(find.text('Connect'));
      await t.pumpAndSettle();
    }

    for (final brightness in Brightness.values) {
      testWidgets('not connected: browse the catalogue, a note, From a file (${brightness.name})', (t) async {
        tall(t);
        t.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
        await pumpApp(t, prefs: prefs, client: github());
        await appsTab(t);
        expect(Theme.of(t.element(find.byType(AppsScreen))).brightness, brightness);
        expect(find.byKey(const ValueKey('apps-browse-note')), findsOneWidget);
        expect(find.byKey(const ValueKey('apps-from-file')), findsOneWidget);
        expect(find.text('FROM OPENDASH'), findsOneWidget);
        expect(find.text('MORE APPS'), findsOneWidget);
        expect(find.byKey(const ValueKey('apps-install-openauto')), findsOneWidget);
        expect(find.byKey(const ValueKey('apps-install-newpipe')), findsOneWidget);
        expect(find.byKey(const ValueKey('apps-howto-google-maps')), findsOneWidget);
        expect(find.byKey(const ValueKey('apps-install-firefox-focus')), findsOneWidget, reason: 'not on the scooter, so Install');
        expect(find.byKey(const ValueKey('apps-in-opendash-firefox-focus')), findsNothing);
        expect(find.textContaining('107 MB'), findsOneWidget, reason: "Focus's download, read from Mozilla's archive");
        expect(find.textContaining('11 MB'), findsOneWidget, reason: "OpenAuto's download, once its release is found");
        expect(find.text('UPDATES · 1'), findsNothing);
        // Every button can be tapped by a thumb.
        for (final e in find.byType(FilledButton).evaluate()) {
          expect(t.getSize(find.byWidget(e.widget)).height, greaterThanOrEqualTo(44));
        }
        expect(t.takeException(), isNull);
      });

      testWidgets('connected: updates, needs you, on your scooter (${brightness.name})', (t) async {
        tall(t);
        t.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
        await pumpApp(t,
            prefs: prefs,
            client: github(),
            adb: FakeAdb(answers: scooter(list: 'package:$_auto\npackage:com.shihab.diplay\npackage:com.asjohn720.openplay\npackage:org.example.notes\n')));
        await connect(t);
        await t.scrollUntilVisible(find.byKey(const ValueKey('open-apps')), 200);
        expect(find.textContaining('4 installed · 1 update · 1 not trusted', findRichText: true), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('open-apps')));
        await t.pumpAndSettle();
        expect(find.byType(AppsScreen), findsOneWidget);
        expect(find.text('UPDATES · 1'), findsOneWidget);
        expect(find.text('0.1.0 → 0.2.1 · Connects to your phone by itself'), findsOneWidget);
        expect(find.text('NEEDS YOU'), findsOneWidget);
        expect(find.byKey(const ValueKey('clean-up')), findsOneWidget);
        expect(find.textContaining('Replaced', findRichText: true), findsOneWidget);
        expect(find.textContaining('by OpenPlay', findRichText: true), findsOneWidget);
        expect(find.text('ON YOUR SCOOTER · 2'), findsOneWidget);
        expect(find.byKey(const ValueKey('unchecked-org.example.notes')), findsOneWidget);
        expect(find.byKey(const ValueKey('apps-install-openauto')), findsNothing, reason: 'installed already');
        expect(find.byKey(const ValueKey('apps-install-openplay')), findsOneWidget);
        expect(Theme.of(t.element(find.byType(AppsScreen))).brightness, brightness);
        expect(t.takeException(), isNull);
      });

      testWidgets("an app's page: by OpenDash's developer, what it replaces, Install, the facts (${brightness.name})", (t) async {
        tall(t);
        t.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
        await pumpApp(t, prefs: prefs, client: github(), adb: FakeAdb(answers: scooter(list: 'package:com.andrerinas.headunitrevived\n')));
        await connect(t);
        await appsTab(t);
        await t.tap(find.byKey(const ValueKey('apps-get-openauto')));
        await t.pumpAndSettle();
        expect(find.byType(AppPage), findsOneWidget);
        expect(find.text('Android Auto · by the developer behind OpenDash'), findsOneWidget);
        expect(find.textContaining("Your Android phone's maps"), findsOneWidget);
        expect(find.text('Replaces Headunit Revived on your scooter'), findsOneWidget);
        expect(find.byKey(const ValueKey('apps-install-openauto')), findsOneWidget);
        expect(find.text('11 MB'), findsOneWidget);
        expect(find.text('AGPL-3.0'), findsOneWidget);
        expect(find.text('Signed by OpenDash'), findsOneWidget);
        expect(find.byKey(const ValueKey('app-page-remove')), findsNothing, reason: 'not on the scooter');
        expect(Theme.of(t.element(find.byType(AppPage))).brightness, brightness);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets("a source this phone can't read: an Install on the scooter action that explains, and the page says so", (t) async {
      tall(t);
      final doc = jsonDecode(kBundledCatalogJson) as Map<String, Object?>;
      for (final e in doc['apps']! as List) {
        if ((e as Map)['id'] == 'firefox-focus') e['releaseUrl'] = 'https://codeberg.org/x/focus/releases';
      }
      CompanionCatalog.useBundledForTest(jsonEncode(doc));
      await pumpApp(t, prefs: prefs, client: github());
      await appsTab(t);
      expect(find.byKey(const ValueKey('apps-install-firefox-focus')), findsNothing);
      final button = find.byKey(const ValueKey('apps-in-opendash-firefox-focus'));
      expect(find.descendant(of: button, matching: find.text('Install on the scooter')), findsOneWidget);
      expect(find.text('On the scooter'), findsNothing, reason: 'reads as if it were already there');
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.textContaining("Open Apps on the scooter's screen"), findsOneWidget);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byKey(const ValueKey('apps-get-firefox-focus')), matching: find.text('Firefox Focus')));
      await t.pumpAndSettle();
      expect(find.byType(AppPage), findsOneWidget);
      expect(find.byKey(const ValueKey('apps-in-opendash-firefox-focus')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-page-in-opendash')), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('not connected: Install asks first, connects, installs the checked app, logs only its id, and comes back to Apps', (t) async {
      tall(t);
      final dir = Directory.systemTemp.createTempSync('apps-flow');
      final adb = FakeAdb(answers: scooter());
      await pumpApp(t, prefs: prefs, client: github(), adb: adb, dir: dir, inspect: inspect, extra: [
        appsConnectProvider.overrideWith((ref) => (context) => ref.read(connectionProvider.notifier).connect('10.1.1.5')),
      ]);
      await appsTab(t);
      await t.tap(find.byKey(const ValueKey('apps-install-openauto')));
      await t.pumpAndSettle();
      expect(find.byType(ConnectFirstSheet), findsOneWidget);
      expect(find.text('Install OpenAuto'), findsOneWidget);
      expect(find.text('11 MB · checked and signed by OpenDash'), findsOneWidget);
      expect(find.text('Find the scooter and connect'), findsOneWidget);
      expect(find.text("OpenAuto installs, then you're back here"), findsOneWidget);

      // Not now: nothing.
      await t.tap(find.byKey(const ValueKey('apps-not-now')));
      await t.pumpAndSettle();
      expect(adb.dials, 0);

      await t.tap(find.byKey(const ValueKey('apps-install-openauto')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('apps-find-scooter')));
      for (var i = 0; i < 200 && find.text('Done').evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Done'), findsOneWidget);
      expect(adb.dials, 1);
      expect(adb.log.where((c) => c.startsWith('install ')).single, endsWith(' -r'));
      expect(adb.log, contains('echo ok'), reason: 'the link is checked before the install');
      expect(find.textContaining('Installed OpenAuto'), findsOneWidget);
      await t.tap(find.text('Done'));
      await t.pumpAndSettle();
      expect(find.byType(AppsScreen), findsOneWidget, reason: 'back on Apps');
      final log = File('${dir.path}/companion.log').readAsStringSync();
      expect(log, contains('apps: install openauto ok'));
      expect(log, isNot(contains('org.example')));
    });

    testWidgets('connected: Install runs at once, with the replaced copy removed only when ticked', (t) async {
      tall(t);
      final dir = Directory.systemTemp.createTempSync('apps-flow');
      final adb = FakeAdb(answers: scooter(list: 'package:com.andrerinas.headunitrevived\n'));
      await pumpApp(t, prefs: prefs, client: github(), adb: adb, dir: dir, inspect: inspect);
      await connect(t);
      await appsTab(t);
      await t.tap(find.byKey(const ValueKey('apps-install-openauto')));
      await t.pumpAndSettle();
      expect(find.byType(ConnectFirstSheet), findsNothing);
      expect(find.byType(ReplaceSheet), findsOneWidget);
      final box = find.byKey(const ValueKey('apps-remove-com.andrerinas.headunitrevived'));
      expect(t.widget<CheckboxListTile>(box).value, isFalse, reason: 'unticked until the rider ticks it');
      await t.tap(box);
      await t.pump();
      await t.tap(find.byKey(const ValueKey('apps-replace-go')));
      for (var i = 0; i < 200 && find.text('Done').evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(adb.log.where((c) => c.startsWith('install ')), hasLength(1));
      expect(adb.log, contains('pm uninstall com.andrerinas.headunitrevived'));
      await t.tap(find.text('Done'));
      await t.pumpAndSettle();
    });

    testWidgets("the scooter card's counts", (t) async {
      final flag = CompanionCatalog.flagged.firstWhere((f) => f['id'] == 's1mods');
      await t.pumpWidget(ProviderScope(
        overrides: [
          catalogOffersProvider.overrideWithValue(true),
          appsSectionsProvider.overrideWithValue(buildAppsSections(
            offered: const [],
            entries: CompanionCatalog.entries,
            installed: [
              _app(_auto, '0.1.0', signer: SignerCheck.genuine),
              _app(_play, '0.1.0', signer: SignerCheck.genuine),
              _app('com.asjohn720.openplay', '1', flag: flag),
              _app('org.schabi.newpipe', '1', signer: SignerCheck.mismatch),
              _app('org.example.notes', '1'),
            ],
            found: {'openauto': _r('0.2.1'), 'openplay': _r('0.2.0')},
            offers: true,
          )),
        ],
        child: const MaterialApp(home: Scaffold(body: AppsCard())),
      ));
      expect(find.text('5 installed · 2 updates · 2 not trusted', findRichText: true), findsOneWidget);
    });
  });
}
