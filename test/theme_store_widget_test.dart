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
import 'package:opendash_companion/store/own_pack.dart';
import 'package:opendash_companion/store/pack_handoff.dart';
import 'package:opendash_companion/ui/make_theme_screen.dart';
import 'package:opendash_companion/ui/open_pack_screen.dart';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/store/sources.dart';
import 'package:opendash_companion/store/store_book.dart';
import 'package:cryptography/cryptography.dart';
import 'package:opendash_companion/theme_pack/pack_format.dart';

import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

Map<String, String> withOpenDash({int build = kOpenDashPackBuild}) => {
  'pm path com.olaelectric.hmiclient': 'package:/x.apk',
  'dumpsys package in.abhijithvijayan.opendash':
      'versionCode=$build\nversionName=0.7.0\n',
  'cat $kOpenDashInbox/accepts.json': jsonEncode({
    'v': 1,
    'auto': false,
    'installed': build,
    'skipped': 0,
  }),
};

Future<FakeAdb> connected(
  WidgetTester t, {
  int build = kOpenDashPackBuild,
  http.Client? client,
  Map<String, Object> prefs = const {},
}) async {
  final adb = FakeAdb(answers: withOpenDash(build: build));
  await pumpApp(
    t,
    prefs: {'ack_version': 2, ...prefs},
    adb: adb,
    client: client,
  );
  await t.enterText(find.byType(TextField), '10.1.1.5');
  await t.tap(find.text('Connect'));
  await t.pumpAndSettle();
  // Themes live on the Themes tab, whichever way the rider came.
  await t.tap(find.byKey(const ValueKey('tab-themes')));
  await t.pumpAndSettle();
  return adb;
}

Future<void> open(WidgetTester t, Widget screen) async {
  final nav = Navigator.of(
    t.element(find.byKey(const ValueKey('theme-store'))),
  );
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
Future<void> settleIo(
  WidgetTester t,
  bool Function() done, {
  int tries = 100,
}) async {
  for (var i = 0; i < tries && !done(); i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }
}

Future<Uint8List> darkPng() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(
    const Rect.fromLTWH(0, 0, 500, 300),
    Paint()..color = const Color(0xFF080A0E),
  );
  final img = await rec.endRecording().toImage(500, 300);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  tearDown(CompanionCatalog.resetForTest);
  final minimal = File('test/fixtures/theme_packs/minimal.odtheme')
      .readAsBytesSync();

  testWidgets(
    'a scooter with OpenDash offers wallpaper themes, theme files, and catalog themes',
    (t) async {
      await connected(t);
      // Make a theme first, above the themes to choose from (owner, 2026-12-13).
      expect(find.text('Make a theme from your photos').hitTestable(), findsOneWidget);
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('theme-store')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Open a theme file'), findsOneWidget);
      expect(find.text('Theme sources'), findsOneWidget);
      await t.scrollUntilVisible(find.byKey(const ValueKey('make-own')), -300, scrollable: find.byType(Scrollable).first);
      await tapOn(t, find.byKey(const ValueKey('make-own')));
      expect(find.byKey(const ValueKey('pick-picture')), findsOneWidget);
    },
  );

  testWidgets(
    'a theme file is shown with its credits and sent apart from the rider\'s own, with a trial',
    (t) async {
      final adb = await connected(t);
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('theme-store')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await open(t, OpenPackScreen(initial: minimal));
      expect(find.byKey(const ValueKey('pack-name')), findsOneWidget);
      expect(find.byKey(const ValueKey('edit-own-pack')), findsNothing);
      expect(find.text('Dark only · version 1'), findsOneWidget);
      expect(find.text('By OpenDash · CC0-1.0'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('send-pack')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('send-pack')));
      await settleIo(t, () => adb.log.any((l) => l.contains(kLookInboxAction)));
      await settleIo(t, () => false, tries: 5);
      final sha = sha256Hex(minimal);
      expect(
        adb.pushedBytes['$kOpenDashInbox/theme-packs/$sha.odtheme.part'],
        minimal,
      );
      final pending = jsonDecode(
        utf8.decode(
          adb.pushedBytes['$kOpenDashInbox/theme-pack-pending.json.part']!,
        ),
      ) as Map<String, dynamic>;
      expect(pending.remove('request'), matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(pending, {
        'v': 1,
        'packs': [
          {'sha256': sha, 'space': kOpenedFileSpace, 'sourceName': 'A theme file'},
        ],
        'try': sha,
      });
      final container = ProviderScope.containerOf(
        t.element(find.byType(Scaffold).first),
      );
      expect(
        container
            .read(storeBookProvider)
            .allSent
            .values
            .single['$kOpenedFileSpace/dusk']!
            .version,
        1,
      );
    },
  );

  testWidgets(
    'an own picture theme reopens with its saved name, side, and placements',
    (t) async {
      await connected(t);
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('theme-store')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      final picture = (await t.runAsync(darkPng))!;
      final saved = ownPackBytes(
        id: 'my-dashboard',
        version: 4,
        name: 'Saved ride',
        side: 'dark',
        png: picture,
        dash: true,
        lock: true,
      );
      final pack = parsePack(saved).pack!;
      expect(isEditableOwnPack(pack), isTrue);
      final nav = Navigator.of(
        t.element(find.byKey(const ValueKey('theme-store'))),
      );
      nav.push<void>(
        MaterialPageRoute(builder: (_) => MakeThemeScreen(editing: pack)),
      );
      await t.pump();
      await settleIo(
        t,
        () => find.byKey(const ValueKey('crop')).evaluate().isNotEmpty,
      );
      expect(find.text('Edit your theme'), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-studio-step-0')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('send-own')));
      await t.pumpAndSettle();
      final parts = t.widget<SegmentedButton<MakeParts>>(
        find.byType(SegmentedButton<MakeParts>),
      );
      expect(parts.selected, {MakeParts.both});
      await t.ensureVisible(find.byKey(const ValueKey('theme-name')));
      await t.pumpAndSettle();
      final name = t.widget<TextField>(
        find.byKey(const ValueKey('theme-name')),
      );
      expect(name.controller!.text, 'Saved ride');
    },
  );

  testWidgets('a theme file that does not pass says why and offers no Send', (
    t,
  ) async {
    await connected(t);
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('theme-store')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    final j = jsonDecode(
      File('test/fixtures/theme_packs/minimal.odtheme').readAsStringSync(),
    ) as Map;
    j['dash'] = {'base': 'someone-else'};
    await open(
      t,
      OpenPackScreen(initial: Uint8List.fromList(utf8.encode(jsonEncode(j)))),
    );
    await t.scrollUntilVisible(
      find.byKey(const ValueKey('pack-refusals')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.byKey(const ValueKey('pack-refusals')), findsOneWidget);
    expect(find.textContaining("another theme's layout"), findsOneWidget);
    expect(find.byKey(const ValueKey('send-pack')), findsNothing);
  });

  testWidgets(
    'an OpenDash known to be older than the first that takes themes is sent nothing',
    (t) async {
      final adb = await connected(t, build: 59959);
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('theme-store')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await open(t, OpenPackScreen(initial: minimal));
      await tapOn(t, find.byKey(const ValueKey('send-pack')));
      expect(find.text('Send anyway?'), findsNothing);
      expect(find.textContaining('0.6.0-beta.10 or later'), findsOneWidget);
      expect(adb.log.where((l) => l.contains('theme-pack')), isEmpty);
    },
  );

  testWidgets(
    'a Classic-style wallpaper becomes a separate named pack without changing Classic',
    (t) async {
      final adb = await connected(t);
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('theme-store')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      final png = (await t.runAsync(darkPng))!;
      await open(t, MakeThemeScreen(initial: png));
      for (var i = 0; i < 30; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await t.pump(const Duration(milliseconds: 300));
      }
      await t.tap(find.byKey(const ValueKey('send-own')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('own-result')), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('theme-name')));
      await t.enterText(find.byKey(const ValueKey('theme-name')), 'River Sky');
      for (var i = 0; i < 30; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await t.pump(const Duration(milliseconds: 200));
      }
      await t.tap(find.byKey(const ValueKey('send-own')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('send-own')));
      await settleIo(
        t,
        () => adb.pushedBytes.containsKey(
          '$kOpenDashInbox/theme-pack-pending.json.part',
        ),
      );
      final pending = jsonDecode(
        utf8.decode(
          adb.pushedBytes['$kOpenDashInbox/theme-pack-pending.json.part']!,
        ),
      ) as Map;
      final sha = pending['packs'][0]['sha256'] as String;
      final bytes =
          adb.pushedBytes['$kOpenDashInbox/theme-packs/$sha.odtheme.part']!;
      final pack = parsePack(bytes).pack!;
      expect(pack.id, matches(RegExp(r'^river-sky-[0-9a-f]{4}$')));
      expect(pack.dash, isA<PackBase>());
      expect(isEditableOwnPack(pack), isTrue);
      expect(
        adb.pushedBytes.containsKey(
          '$kOpenDashInbox/own-picture-pending.json.part',
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'Photo First previews its compact layout and sends a checked theme pack without whole-image dimming',
    (t) async {
      final adb = await connected(t);
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('theme-store')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      final png = (await t.runAsync(darkPng))!;
      await open(t, MakeThemeScreen(initial: png));
      for (var i = 0; i < 30; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await t.pump(const Duration(milliseconds: 200));
      }
      final photoFirstOption = find.byKey(
        const ValueKey('make-for-photoFirst'),
      );
      await t.ensureVisible(photoFirstOption);
      await t.pumpAndSettle();
      await t.tap(photoFirstOption);
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: photoFirstOption,
          matching: find.byIcon(Icons.radio_button_checked_rounded),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('extra-shade')), findsNothing);
      expect(
        find.text('Compact readings leave more of the image clear.'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const ValueKey('send-own')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('theme-name')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('theme-name')), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('theme-name')), 'River Sky');
      for (var i = 0; i < 30; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await t.pump(const Duration(milliseconds: 200));
      }
      await t.ensureVisible(find.byKey(const ValueKey('send-own')));
      await t.pumpAndSettle();
      final resultText = t
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('own-result')),
              matching: find.byType(Text),
            ),
          )
          .last
          .data;
      expect(
        t
            .widget<FilledButton>(find.byKey(const ValueKey('send-own')))
            .onPressed,
        isNotNull,
        reason: resultText,
      );
      await t.tap(find.byKey(const ValueKey('send-own')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('send-own')));
      await settleIo(
        t,
        () => adb.pushedBytes.containsKey(
          '$kOpenDashInbox/theme-pack-pending.json.part',
        ),
      );

      final pending = jsonDecode(
        utf8.decode(
          adb.pushedBytes['$kOpenDashInbox/theme-pack-pending.json.part']!,
        ),
      ) as Map<String, dynamic>;
      expect(pending['packs'], hasLength(1));
      final sha = pending['packs'][0]['sha256'] as String;
      final bytes =
          adb.pushedBytes['$kOpenDashInbox/theme-packs/$sha.odtheme.part']!;
      final pack = parsePack(bytes).pack!;
      expect(pack.id, matches(RegExp(r'^river-sky-[0-9a-f]{4}$')));
      expect(pack.dash, isA<PackElements>());
      expect(isEditablePhotoFirstPack(pack), isTrue);
      expect(
        adb.pushedBytes.containsKey(
          '$kOpenDashInbox/own-picture-pending.json.part',
        ),
        isFalse,
      );
    },
  );

  group('sources', () {
    const indexUrl = 'https://themes.example.org/v1/index.json';
    late String key;
    late http.Client client;
    late Uint8List v2;

    setUp(() async {
      final pair = await Ed25519().newKeyPair();
      key = base64.encode((await pair.extractPublicKey()).bytes);
      final j = jsonDecode(utf8.decode(minimal)) as Map;
      v2 = Uint8List.fromList(utf8.encode(jsonEncode({...j, 'version': 2})));
      Map<String, Object?> entry(Uint8List f, int v) => {
        'id': 'dusk',
        'version': v,
        'name': 'Dusk',
        'blurb': 'Night',
        'sha256': sha256Hex(f),
        'bytes': f.length,
        'url': 'dusk-$v.odtheme',
      };
      final body = utf8.encode(
        jsonEncode({
          'format': 1,
          'name': 'Dusk Themes',
          'issued': 3,
          'packs': [entry(v2, 2)],
        }),
      );
      final sig = base64.encode(
        (await Ed25519().sign(body, keyPair: pair)).bytes,
      );
      client = MockClient(
        (r) async => switch (r.url.toString()) {
          indexUrl => http.Response.bytes(body, 200),
          '$indexUrl.sig' => http.Response(sig, 200),
          'https://themes.example.org/v1/dusk-2.odtheme' => http.Response.bytes(
            v2,
            200,
          ),
          _ => http.Response('', 404),
        },
      );
    });

    Future<void> toSources(WidgetTester t) async {
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('theme-sources')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(find.byKey(const ValueKey('theme-sources')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('theme-sources')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await settleIo(
        t,
        () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      );
      await t.pumpAndSettle();
    }

    testWidgets(
      'a source is added from its link after the one warning, and its theme sent into its own space',
      (t) async {
        final adb = await connected(t, client: client);
        await toSources(t);
        // The gallery is built in, but its themes are on the Themes tab:
        // with nothing to update it is not listed again here.
        expect(find.text('No sources yet'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('source-$kGalleryUrl')),
          findsNothing,
        );
        await tapOn(t, find.byKey(const ValueKey('add-source')));
        await t.enterText(
          find.byKey(const ValueKey('source-link')),
          sourceLinkOf(url: indexUrl, key: key, name: 'Dusk Themes'),
        );
        await tapOn(t, find.byKey(const ValueKey('source-add')));
        expect(find.text(kSourceTrustWarning), findsOneWidget);
        await tapOn(t, find.text('Add'));
        await settleIo(
          t,
          () => find
              .byKey(const ValueKey('source-$indexUrl'))
              .evaluate()
              .isNotEmpty,
        );
        await t.pumpAndSettle();
        expect(find.text('themes.example.org · 1 theme'), findsOneWidget);

        await tapOn(t, find.byKey(const ValueKey('source-$indexUrl')));
        await t.ensureVisible(find.byKey(const ValueKey('send-dusk')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('send-dusk')));
        await settleIo(
          t,
          () => adb.pushedBytes.containsKey(
            '$kOpenDashInbox/theme-pack-pending.json.part',
          ),
        );
        final pending = jsonDecode(
          utf8.decode(
            adb.pushedBytes['$kOpenDashInbox/theme-pack-pending.json.part']!,
          ),
        );
        expect(pending['packs'], [
          {
            'sha256': sha256Hex(v2),
            'space': spaceOf(key),
            'sourceName': 'Dusk Themes',
          },
        ]);
        expect(
          adb.pushedBytes['$kOpenDashInbox/theme-packs/${sha256Hex(v2)}.odtheme.part'],
          v2,
        );
      },
    );

    testWidgets('a bad link is refused in the dialog', (t) async {
      await connected(t, client: client);
      await toSources(t);
      await tapOn(t, find.byKey(const ValueKey('add-source')));
      await t.enterText(
        find.byKey(const ValueKey('source-link')),
        'http://themes.example.org/index.json',
      );
      await tapOn(t, find.byKey(const ValueKey('source-add')));
      expect(find.textContaining('Paste the source link'), findsOneWidget);
    });

    Map<String, Object> withSource({required int sentVersion}) => {
      'theme_store_sources': jsonEncode([
        StoredSource(url: indexUrl, key: key, name: 'Dusk Themes').toJson(),
      ]),
      'theme_store_sent': jsonEncode({
        '10.1.1.5': [
          SentPack(
            space: spaceOf(key),
            id: 'dusk',
            version: sentVersion,
            sha256: 'x',
            name: 'Dusk',
          ).toJson(),
        ],
      }),
    };

    testWidgets(
      'a higher version of a theme sent from here is shown as an update, sent only when tapped',
      (t) async {
        final adb = await connected(
          t,
          client: client,
          prefs: withSource(sentVersion: 1),
        );
        await toSources(t);
        expect(find.byKey(const ValueKey('updates-badge')), findsOneWidget);
        await tapOn(t, find.byKey(const ValueKey('source-$indexUrl')));
        expect(find.text('Update: v2'), findsOneWidget);
        expect(adb.log.where((l) => l.contains('theme-pack')), isEmpty);
        expect(find.text('Send the update'), findsOneWidget);
      },
    );

    testWidgets(
      'removing a source asks whether to forget its themes on the phone',
      (t) async {
        await connected(t, client: client, prefs: withSource(sentVersion: 1));
        await toSources(t);
        await tapOn(t, find.byKey(const ValueKey('source-$indexUrl')));
        await tapOn(t, find.byKey(const ValueKey('remove-source')));
        await tapOn(t, find.byKey(const ValueKey('forget-themes')));
        await tapOn(t, find.byKey(const ValueKey('confirm-remove')));
        expect(find.byKey(const ValueKey('source-$indexUrl')), findsNothing);
        expect(
          find.byKey(const ValueKey('source-$kGalleryUrl')),
          findsNothing,
          reason: 'the gallery is on the Themes tab',
        );
        final container = ProviderScope.containerOf(
          t.element(find.byType(Scaffold).last),
        );
        expect(container.read(storeBookProvider).sentTo('10.1.1.5'), isEmpty);
      },
    );

    testWidgets(
      'a flagged source is warned about with Remove and Keep, and kept gets no updates',
      (t) async {
        final base = jsonDecode(
          File('test/fixtures/catalog/bundled.json').readAsStringSync(),
        ) as Map<String, Object?>;
        CompanionCatalog.useBundledForTest(
          jsonEncode({
            ...base,
            'flaggedThemeSources': [
              {'url': indexUrl, 'reason': 'Pictures that look like warnings.'},
            ],
          }),
        );
        await connected(t, client: client, prefs: withSource(sentVersion: 1));
        await toSources(t);
        expect(find.byKey(const ValueKey('flag-ask')), findsOneWidget);
        expect(find.byKey(const ValueKey('updates-badge')), findsNothing);
        await tapOn(t, find.text('Keep'));
        expect(find.byKey(const ValueKey('flag-ask')), findsNothing);
        expect(
          find.textContaining('No updates from it until the flag goes'),
          findsOneWidget,
        );
        CompanionCatalog.useBundledForTest(
          File('test/fixtures/catalog/bundled.json').readAsStringSync(),
        );
      },
    );

    testWidgets('a recommended source is added without the warning', (t) async {
      final base = jsonDecode(
        File('test/fixtures/catalog/bundled.json').readAsStringSync(),
      ) as Map<String, Object?>;
      CompanionCatalog.useBundledForTest(
        jsonEncode({
          ...base,
          'themeSources': [
            {
              'name': 'Dusk Themes',
              'url': indexUrl,
              'key': key,
              'blurb': 'Night skies',
            },
          ],
        }),
      );
      await connected(t, client: client);
      await toSources(t);
      expect(find.text('Recommended'), findsOneWidget);
      await tapOn(t, find.text('Add'));
      expect(find.text(kSourceTrustWarning), findsNothing);
      await settleIo(
        t,
        () => find
            .byKey(const ValueKey('source-$indexUrl'))
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byKey(const ValueKey('source-$indexUrl')), findsOneWidget);
      CompanionCatalog.useBundledForTest(
        File('test/fixtures/catalog/bundled.json').readAsStringSync(),
      );
    });
  });
}
