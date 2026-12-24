import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/state/notices.dart';
import 'package:opendash_companion/state/official_build.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/projection.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/theme_picker.dart';
import 'package:opendash_companion/ui/unofficial_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

const _pin = 'AB12CD';

void main() {
  group('which builds may use the app list', () {
    test('signed with the official key: official, whatever the case', () {
      expect(catalogStanding(pinned: _pin, debug: false, own: ['ab12cd']), CatalogStanding.official);
      expect(catalogStanding(pinned: _pin, debug: false, own: ['00', 'ab12cd']), CatalogStanding.official, reason: 'a rotated key keeps the old one in its history');
    });

    test('signed with another key, as read: the only one held back', () {
      final s = catalogStanding(pinned: _pin, debug: false, own: ['ffff']);
      expect(s, CatalogStanding.unofficial);
      expect(s.allowed, isFalse);
    });

    test('no pinned key (a dev, test or CI build) or a debug build: allowed', () {
      expect(catalogStanding(pinned: '', debug: false, own: ['ffff']), CatalogStanding.developer);
      expect(catalogStanding(pinned: _pin, debug: true, own: ['ffff']), CatalogStanding.developer);
      expect(CatalogStanding.developer.allowed, isTrue);
    });

    test('a signer that could not be read: allowed', () {
      expect(catalogStanding(pinned: _pin, debug: false, own: null), CatalogStanding.unreadable);
      expect(catalogStanding(pinned: _pin, debug: false, own: const []), CatalogStanding.unreadable);
      expect(CatalogStanding.unreadable.allowed, isTrue);
    });
  });

  group('read once at start', () {
    tearDown(() => OfficialBuild.standingForTest = CatalogStanding.developer);

    test('another key: logged once, without the fingerprint', () async {
      final lines = <String>[];
      const theirs = 'ffeeddccbbaa99887766554433221100ffeeddccbbaa99887766554433221100';
      final s = await OfficialBuild.settle(pinned: _pin, readOwn: () async => [theirs], log: lines.add, debug: false);
      expect(s, CatalogStanding.unofficial);
      expect(OfficialBuild.standing, CatalogStanding.unofficial);
      expect(lines, hasLength(1));
      expect(lines.single, startsWith('official build: no'));
      expect(lines.single, isNot(contains('ffeedd')));
    });

    test('a read that throws or hangs: allowed, nothing logged', () async {
      final lines = <String>[];
      expect(await OfficialBuild.settle(pinned: _pin, readOwn: () async => throw StateError('no'), log: lines.add, debug: false), CatalogStanding.unreadable);
      expect(await OfficialBuild.settle(pinned: _pin, readOwn: () => Completer<List<String>>().future, log: lines.add, debug: false),
          CatalogStanding.unreadable);
      expect(lines, isEmpty);
    });

    test('a debug or unpinned build never reads its signer', () async {
      var reads = 0;
      Future<List<String>> read() async {
        reads++;
        return ['ffff'];
      }

      expect(await OfficialBuild.settle(pinned: _pin, readOwn: read, debug: true), CatalogStanding.developer);
      expect(await OfficialBuild.settle(pinned: '', readOwn: read, debug: false), CatalogStanding.developer);
      expect(reads, 0);
    });

    test('the official key: official, nothing logged', () async {
      final lines = <String>[];
      expect(await OfficialBuild.settle(pinned: _pin, readOwn: () async => ['ab12cd'], log: lines.add, debug: false), CatalogStanding.official);
      expect(lines, isEmpty);
    });
  });

  test('the phone step looks nothing up in an unofficial build', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Prefs(await SharedPreferences.getInstance());
    var asked = 0;
    final c = ProviderContainer(overrides: [
      prefsProvider.overrideWithValue(prefs),
      catalogOffersProvider.overrideWithValue(false),
      appLogProvider.overrideWithValue(AppLog(File('${Directory.systemTemp.createTempSync('official').path}/c.log'))),
      httpProvider.overrideWithValue(MockClient((_) async {
        asked++;
        return http.Response('', 404);
      })),
    ]);
    addTearDown(c.dispose);
    await c.read(projectionReleasesProvider.notifier).prepare();
    expect(c.read(projectionReleasesProvider), isNull);
    expect(asked, 0);
  });

  group('on screen', () {
    const host = '10.1.1.5';
    final scooter = {
      'pm path com.olaelectric.hmiclient': 'package:/x.apk',
      'pm list packages -3': 'package:in.abhijithvijayan.opendash\npackage:org.example.testmod\n',
      'dumpsys package': '    versionCode=59957 minSdk=29\n    versionName=0.6.0-beta.7\n',
      'cat $kOpenDashInbox/accepts.json': '{"v":1,"auto":false,"installed":59957,"skipped":0,"beta":true,"usage":{"payload":{"gen":"1","moveos":"4.6.14"}}}',
    };

    setUp(() {
      final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
      CompanionCatalog.useBundledForTest(jsonEncode({
        ...doc,
        'links': {...?(doc['links'] as Map?)?.cast<String, Object?>(), 'companion': 'https://apps.opendash.abhijithvijayan.in/companion'},
        'flagged': [
          {'id': 'test-mod', 'name': 'Test Mod', 'reason': 'Not from OpenDash.', 'packagePrefixes': ['org.example.testmod']},
        ],
        'notices': [
          {'id': 'phone-news', 'kind': 'info', 'title': 'Phone news', 'body': 'Hello.', 'show': 'phone', 'minVersion': '0.6.0-beta.7'},
        ],
      }));
    });
    tearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));

    Future<void> connect(WidgetTester t) async {
      await t.enterText(find.byType(TextField), host);
      await t.scrollUntilVisible(find.text('Connect'), 200, scrollable: find.byType(Scrollable).first);
      await t.ensureVisible(find.text('Connect'));
      await t.tap(find.text('Connect'));
      await t.pumpAndSettle();
    }

    // Tall enough that the Themes list is built whole.
    void tall(WidgetTester t) {
      t.view.physicalSize = const Size(800, 3200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    Future<void> themesTab(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pumpAndSettle();
    }

    for (final brightness in Brightness.values) {
      testWidgets('not connected: the card in place of the themes, notices still shown (${brightness.name})', (t) async {
        tall(t);
        t.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
        final opened = <Uri>[];
        await pumpApp(t, prefs: {'ack_version': kAckVersion, 'notify_asked': true}, extra: [
          catalogOffersProvider.overrideWithValue(false),
          noticeUrlOpenerProvider.overrideWithValue((u) async {
            opened.add(u);
            return true;
          }),
        ]);
        expect(find.byKey(const ValueKey('notice-phone-news')), findsOneWidget);
        await themesTab(t);
        expect(Theme.of(t.element(find.byType(UnofficialCompanionCard))).brightness, brightness);
        expect(find.byType(ThemeGallery), findsNothing);
        expect(find.text('Choose a dashboard theme'), findsNothing);
        expect(find.text("This isn't an official OpenDash Companion, so it can't use OpenDash's app list."), findsOneWidget);
        expect(find.text('Get the official one from apps.opendash.abhijithvijayan.in.'), findsOneWidget);
        expect(find.byKey(const ValueKey('themes-connect')), findsOneWidget);
        expect(find.byKey(const ValueKey('theme-store')), findsOneWidget, reason: 'packs are not the app list');
        expect(find.byKey(const ValueKey('notice-phone-news')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('unofficial-companion-get')));
        await t.pumpAndSettle();
        expect(opened, [Uri.parse('https://apps.opendash.abhijithvijayan.in/companion')]);
      });
    }

    testWidgets('an official build shows the themes and no card', (t) async {
      tall(t);
      await pumpApp(t, prefs: {'ack_version': kAckVersion, 'notify_asked': true});
      await themesTab(t);
      expect(find.byType(ThemeGallery), findsOneWidget);
      expect(find.byType(UnofficialCompanionCard), findsNothing);
    });

    for (final offers in [false, true]) {
      testWidgets('connected, ${offers ? 'official' : 'unofficial'}: flagged apps still warned, the picker ${offers ? 'shown' : 'withheld'}', (t) async {
        tall(t);
        await pumpApp(t,
            prefs: {'ack_version': kAckVersion, 'notify_asked': true},
            adb: FakeAdb(answers: scooter),
            extra: [catalogOffersProvider.overrideWithValue(offers)]);
        await connect(t);
        expect(find.byType(UnofficialCompanionCard), offers ? findsNothing : findsOneWidget);
        expect(find.textContaining('1 not trusted', findRichText: true), findsOneWidget, reason: "the scooter screen's Apps card");
        await t.tap(find.byKey(const ValueKey('tab-apps')));
        await t.pumpAndSettle();
        expect(find.text('OpenDash warns about one app here'), findsOneWidget);
        expect(find.byType(UnofficialCompanionCard), offers ? findsNothing : findsOneWidget);
        await themesTab(t);
        expect(find.byType(ThemePicker), offers ? findsOneWidget : findsNothing);
        expect(find.byType(UnofficialCompanionCard), offers ? findsNothing : findsOneWidget);
      });
    }
  });
}
