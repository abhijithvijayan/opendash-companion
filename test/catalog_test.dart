import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:opendash_companion/adb/adb_api.g.dart';

import 'apk_signer_test.dart' show fakeApk, toybox;
import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

/// OpenDash's app list, read from the bundled copy, the kept one, and the
/// signed file it publishes, against files in `test/fixtures/catalog/`
/// signed with the throwaway key beside them (`changed.json` raises
/// `issued` to 8, gives Brave another signer and revokes NewPipe).
void main() {
  const dir = 'test/fixtures/catalog';
  String fx(String name) => File('$dir/$name').readAsStringSync();
  final key = fx('test_key.pub.b64').trim();
  const brave = 'com.brave.browser';
  const braveSigner = '9c2db70513515fdbfbbc585b3edf3d7123d4dc67c94ffd306361c1d79bbf18ac';

  late Prefs prefs;
  late List<http.Request> requests;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = Prefs(await SharedPreferences.getInstance());
    requests = [];
  });
  tearDown(CompanionCatalog.resetForTest);

  /// Serves [name].json and the signature of [sig] (default [name]).
  MockClient serve(String name, {String? sig, String? body, String etag = '"e1"'}) => MockClient((r) async {
        requests.add(r);
        if (r.url.toString() == kCatalogUrl) {
          if (r.headers['If-None-Match'] == etag) return http.Response('', 304);
          return http.Response(body ?? fx('$name.json'), 200, headers: {'etag': etag});
        }
        if (r.url.toString() == '$kCatalogUrl.sig') return http.Response(fx('${sig ?? name}.json.sig'), 200);
        return http.Response('', 404);
      });

  Future<CatalogDoc?> refresh(http.Client client) => CompanionCatalog.refresh(prefs, client, publicKey: key);

  test('themes: the list in use, else the bundled copy', () async {
    expect([for (final e in CompanionCatalog.themes) e['id']], ['classic', 'apex', 'pulse', 'ember', 'cockpit', 'blades', 'ribbon', 'terrain']);
    await refresh(serve('channels'));
    expect([for (final e in CompanionCatalog.themes) e['id']], ['classic', 'apex', 'nova', 'dusk', 'mono'],
        reason: 'odd is on a channel no build knows');
  });

  test('a list without themes keeps the bundled ones', () async {
    expect((await refresh(serve('changed')))?.themes, isEmpty);
    expect([for (final e in CompanionCatalog.themes) e['id']], ['classic', 'apex', 'pulse', 'ember', 'cockpit', 'blades', 'ribbon', 'terrain']);
  });

  test('a held version, as OpenDash decides it', () {
    final app = KnownApp.fromJson({'name': 'A', 'skipVersions': ['1.100.59'], 'maxVersion': '2.0'});
    expect(app.badVersion('1.100.59'), isTrue);
    expect(app.badVersion('v1.100.59'), isTrue);
    expect(app.badVersion('1.100.59-beta1'), isFalse);
    expect(app.badVersion('2.0.1'), isTrue);
    expect(app.badVersion('2.0'), isFalse);
    expect(app.badVersion(null), isFalse, reason: 'a version not read is not a bad one');
    expect(KnownApp.fromJson({'name': 'A'}).badVersion('1.100.59'), isFalse);
  });

  test('bundled copy names Brave', () {
    expect(appLabel(brave), 'Brave');
    expect(knownApps[brave]!.tile, 'Browser');
    expect(knownApps['org.schabi.newpipe']!.appName, isNull, reason: 'no appName: the tile is its name');
    expect(knownApps['com.hxmst.otablocker']!.hidden, isTrue);
  });

  test('signer check uses the fetched copy', () async {
    expect(checkSigner(knownApps[brave]!, [braveSigner]), SignerCheck.genuine);
    final doc = await refresh(serve('changed'));
    expect(doc?.issued, 8);
    expect(checkSigner(knownApps[brave]!, [braveSigner]), SignerCheck.mismatch);
    expect(knownApps['org.schabi.newpipe']!.revoked, isTrue);
    expect(requests.map((r) => (r.url.toString(), r.headers['User-Agent'])), [
      (kCatalogUrl, kUserAgent),
      ('$kCatalogUrl.sig', kUserAgent),
    ]);
    expect(prefs.catalogJson, fx('changed.json'));
    expect(prefs.catalogSig, fx('changed.json.sig'));
    expect(prefs.catalogEtag, '"e1"');
  });

  group('rejected copies', () {
    Future<void> rejected(MockClient client) async {
      final before = CompanionCatalog.byPackage;
      expect(await refresh(client), isNull);
      expect(CompanionCatalog.byPackage, same(before));
      expect(knownApps[brave]!.signer, braveSigner);
      expect(prefs.catalogJson, isNull);
      expect(prefs.catalogEtag, isNull);
    }

    test('parse', () => rejected(serve('changed', body: '{"schema": 1, "issued": 9}')));
    test('signature', () => rejected(serve('changed', sig: 'signed')));
    test('issued 0, older than any copy', () => rejected(serve('v0')));
    test('a newer schema', () => rejected(serve('changed', body: fx('changed.json').replaceFirst('"schema": 1', '"schema": 2'))));
    test('unreachable', () => rejected(MockClient((_) async => http.Response('', 500))));
    test('no signature', () => rejected(MockClient((r) async => r.url.path.endsWith('.sig')
        ? http.Response('', 404)
        : http.Response(fx('changed.json'), 200))));

    test('older than the copy in use', () async {
      await refresh(serve('changed'));
      final before = CompanionCatalog.byPackage;
      expect(await refresh(serve('no_weather', etag: '"e2"')), isNull);
      expect(CompanionCatalog.byPackage, same(before));
      expect(prefs.catalogJson, fx('changed.json'));
      expect(prefs.catalogEtag, '"e1"');
    });

    test('no key: nothing is fetched', () async {
      expect(await CompanionCatalog.refresh(prefs, serve('changed'), publicKey: ''), isNull);
      expect(requests, isEmpty);
    });
  });

  test('an entry that does not read, or claims to be a system app, is dropped on its own', () async {
    expect(await refresh(serve('odd')), isNotNull);
    expect(knownApps['org.example.fake'], isNull);
    expect(knownApps['org.example.sneaky'], isNull);
    expect(appLabel(brave), 'Brave');
  });

  test('remembered app still named after it is dropped', () async {
    await CompanionCatalog.remember(prefs, ['org.breezyweather', 'com.example.mod']);
    expect(prefs.rememberedApps.keys, ['org.breezyweather']);
    expect(await refresh(serve('no_weather')), isNotNull);
    expect(appLabel('org.breezyweather'), 'Breezy Weather');
    expect(knownApps['org.breezyweather']!.hidden, isTrue);

    // And after the app is opened again.
    CompanionCatalog.resetForTest();
    await CompanionCatalog.load(prefs, publicKey: key);
    expect(knownApps['org.breezyweather']!.hidden, isTrue);
    expect(knownApps['org.schabi.newpipe'], isNotNull);
  });

  group('load', () {
    test('takes the kept copy when it verifies', () async {
      await refresh(serve('changed'));
      CompanionCatalog.resetForTest();
      expect(knownApps[brave]!.signer, braveSigner);
      await CompanionCatalog.load(prefs, publicKey: key);
      expect(knownApps[brave]!.signer, isNot(braveSigner));
    });

    test('keeps the bundled copy when the kept one does not verify, or is older', () async {
      await prefs.setCatalogJson(fx('changed.json').replaceFirst('"issued": 8', '"issued": 80'));
      await prefs.setCatalogSig(fx('changed.json.sig'));
      await CompanionCatalog.load(prefs, publicKey: key);
      expect(knownApps[brave]!.signer, braveSigner);
      await prefs.setCatalogJson(fx('v0.json'));
      await prefs.setCatalogSig(fx('v0.json.sig'));
      await CompanionCatalog.load(prefs, publicKey: key);
      expect(knownApps.containsKey('org.example.zzz'), isFalse);
    });
  });

  group('when GitHub Pages does not answer', () {
    const mirrorCatalog = 'https://opendash-releases.abhijithvijayan.workers.dev/catalog/v1/catalog.json';

    test('the list is fetched from each mirroring update source, in order', () {
      expect(CompanionCatalog.catalogLocations(null), [(kCatalogUrl, null), (mirrorCatalog, null)]);
      final pin = 'ab' * 32;
      expect(
          CompanionCatalog.catalogLocations([
            UpdateSource('https://[2001:db8::7]:8443/gh', certSha256: pin),
            const UpdateSource('https://api.github.com'),
            const UpdateSource(kMirrorBase),
          ]),
          [(kCatalogUrl, null), (mirrorCatalog, null), ('https://[2001:db8::7]:8443/catalog/v1/catalog.json', pin)]);
    });

    for (final status in [0, 403, 404, 429, 503]) {
      test('Pages answering $status: the mirror\'s copy, checked the same way', () async {
        final client = MockClient((r) async {
          requests.add(r);
          final u = r.url.toString();
          if (u.startsWith(kCatalogUrl)) {
            if (status == 0) throw const SocketException('blocked');
            return http.Response('', status);
          }
          if (u == mirrorCatalog) return http.Response(fx('changed.json'), 200, headers: {'etag': '"m"'});
          if (u == '$mirrorCatalog.sig') return http.Response(fx('changed.json.sig'), 200);
          return http.Response('', 404);
        });
        expect((await refresh(client))?.issued, 8);
        expect(prefs.catalogEtag, isNull, reason: "only the list's own address keeps an ETag");
      });
    }

    test("a mirror's copy with a bad signature is not taken", () async {
      final client = MockClient((r) async {
        final u = r.url.toString();
        if (u == mirrorCatalog) return http.Response(fx('changed.json'), 200);
        if (u == '$mirrorCatalog.sig') return http.Response(fx('signed.json.sig'), 200);
        return http.Response('', 503);
      });
      expect(await refresh(client), isNull);
      expect(prefs.catalogJson, isNull);
    });

    test('a pinned source is asked through its own client', () async {
      final pin = 'ab' * 32;
      final pinnedCalls = <String>[];
      CompanionCatalog.useBundledForTest(fx('changed.json').replaceFirst('{', '{"updateSources": [{"url": "https://203.0.113.5/gh", "certSha256": "$pin"}],'));
      addTearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));
      final down = MockClient((_) async => http.Response('', 503));
      final pinned = MockClient((r) async {
        pinnedCalls.add(r.url.toString());
        return http.Response('', 503);
      });
      await CompanionCatalog.refresh(prefs, down, publicKey: key, pinned: (p) {
        expect(p, pin);
        return pinned;
      });
      expect(pinnedCalls, ['https://203.0.113.5/catalog/v1/catalog.json']);
    });
  });

  group('etag', () {
    test('is sent while the kept copy is in use, and a 304 keeps it', () async {
      final client = serve('changed');
      await refresh(client);
      expect(await refresh(client), isNull);
      expect(requests.last.headers['If-None-Match'], '"e1"');
      expect(requests.where((r) => r.url.path.endsWith('.sig')), hasLength(1));
      expect(knownApps[brave]!.signer, isNot(braveSigner));
    });

    test('is not sent for a kept copy that no longer verifies', () async {
      await prefs.setCatalogJson(fx('changed.json'));
      await prefs.setCatalogSig(fx('signed.json.sig'));
      await prefs.setCatalogEtag('"e1"');
      await CompanionCatalog.load(prefs, publicKey: key);
      expect(await refresh(serve('changed')), isNotNull);
      expect(requests.first.headers['If-None-Match'], isNull);
    });
  });

  test('a refresh while one is running does nothing', () async {
    final gate = Completer<void>();
    final client = MockClient((r) async {
      requests.add(r);
      await gate.future;
      return http.Response(fx(r.url.path.endsWith('.sig') ? 'changed.json.sig' : 'changed.json'), 200);
    });
    final first = refresh(client);
    expect(await refresh(client), isNull);
    gate.complete();
    expect((await first)?.issued, 8);
    expect(requests.where((r) => !r.url.path.endsWith('.sig')), hasLength(1));
  });

  group('on the Apps tab', () {
    Future<void> showApp(WidgetTester t, String pkg, {bool? beta}) async {
      await pumpApp(t,
          prefs: {'ack_version': kAckVersion, 'beta_updates': ?beta},
          adb: FakeAdb(answers: {
            'pm path com.olaelectric.hmiclient': 'package:/x.apk',
            'pm list packages -3': 'package:$pkg\n',
            'dumpsys package $pkg': '    versionName=1.0\n',
          }));
      await t.enterText(find.byType(TextField), '10.1.1.5');
      await t.tap(find.text('Connect'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tab-apps')));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(ValueKey('other-app-$pkg')), 200);
    }

    testWidgets('revoked app warns: in Needs you, and its page says why', (t) async {
      await t.runAsync(() => refresh(serve('changed')));
      await showApp(t, 'org.schabi.newpipe');
      expect(find.text('NEEDS YOU'), findsOneWidget);
      expect(find.textContaining('No longer safe', findRichText: true), findsOneWidget);
      expect(find.text('Not offered by OpenDash right now'), findsNothing);
      await t.tap(find.byKey(const ValueKey('other-app-org.schabi.newpipe')));
      await t.pumpAndSettle();
      expect(find.text('OpenDash no longer considers NewPipe safe to keep'), findsOneWidget);
      expect(find.byKey(const ValueKey('app-page-remove')), findsOneWidget);
    });

    testWidgets('a list that drops an app while its signer is read leaves a tile that still shows', (t) async {
      // Weather's copy is signed by another key; while the next app is
      // read, a list without Weather lands, before Weather is remembered.
      final adb = _SwapMidRead(fakeApk([1, 2, 3]), () => refresh(serve('no_weather')));
      await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: adb);
      await t.enterText(find.byType(TextField), '10.1.1.5');
      await t.tap(find.text('Connect'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(knownApps['org.breezyweather'], isNull);
      await t.tap(find.byKey(const ValueKey('tab-apps')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('other-app-org.breezyweather')));
      await t.pumpAndSettle();
      final warning = find.text("Not signed by org.breezyweather's developer, so it isn't the app OpenDash installs. "
          'Remove it unless you put this copy there yourself.');
      await t.scrollUntilVisible(warning, 200);
      expect(warning, findsOneWidget);
    });

    testWidgets('a beta app says not offered right now to a rider on stable', (t) async {
      await t.runAsync(() => refresh(serve('channels')));
      await showApp(t, 'org.breezyweather');
      expect(find.textContaining('Not offered by OpenDash right now'), findsOneWidget);
    });

    testWidgets('and is offered as usual on beta', (t) async {
      await t.runAsync(() => refresh(serve('channels')));
      await showApp(t, 'org.breezyweather', beta: true);
      expect(find.text('Breezy Weather'), findsOneWidget);
      expect(find.textContaining('Not offered by OpenDash right now'), findsNothing);
    });

    // holds.json: Breezy Weather skips 1.0, NewPipe offers nothing above
    // 0.9, Organic Maps skips 1.0-beta1.
    const held = 'This version has problems. OpenDash on the scooter will offer the way back.';

    testWidgets('a skipped version says it has problems', (t) async {
      await t.runAsync(() => refresh(serve('holds')));
      await showApp(t, 'org.breezyweather');
      expect(find.text(held), findsOneWidget);
    });

    testWidgets('a version above maxVersion says it has problems', (t) async {
      await t.runAsync(() => refresh(serve('holds')));
      await showApp(t, 'org.schabi.newpipe');
      expect(find.text(held), findsOneWidget);
    });

    testWidgets('held and hidden: the held line alone, not "not offered" as well', (t) async {
      await t.runAsync(() => refresh(serve('holds')));
      await showApp(t, 'com.hxmst.otablocker');
      expect(find.text(held), findsOneWidget);
      expect(find.textContaining('Not offered by OpenDash right now'), findsNothing);
    });

    testWidgets('a release is not the pre-release that is skipped', (t) async {
      await t.runAsync(() => refresh(serve('holds')));
      await showApp(t, 'app.organicmaps.web');
      expect(find.text(held), findsNothing);
    });

    testWidgets('nothing held, nothing said', (t) async {
      await showApp(t, 'org.breezyweather');
      expect(find.text(held), findsNothing);
    });

    testWidgets('hidden app says not offered right now', (t) async {
      await showApp(t, 'com.hxmst.otablocker');
      expect(find.textContaining('Not offered by OpenDash right now'), findsOneWidget);
      expect(find.textContaining('safe to keep'), findsNothing);
    });
  });
}

class _SwapMidRead extends FakeAdb {
  _SwapMidRead(this.apk, this.swap)
      : super(answers: {
          'pm path com.olaelectric.hmiclient': 'package:/x.apk',
          'pm path org.breezyweather': 'package:/data/app/w/base.apk',
          'pm list packages -3': 'package:org.breezyweather\npackage:com.example.mod\n',
          'dumpsys package org.breezyweather': '    versionName=6.2.2\n',
        });
  final Uint8List apk;
  final Future<Object?> Function() swap;

  @override
  Future<ShellReply> shell(String cmd) async {
    if (cmd == 'dumpsys package com.example.mod') await swap();
    return toybox(cmd, apk) ?? await super.shell(cmd);
  }
}
