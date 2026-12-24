import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/releases/notify.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/releases/update_worker.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/store/sources.dart';
import 'package:opendash_companion/store/store_book.dart';
import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';

MockClient _client({int build = 2041, List<String>? seen}) => MockClient((req) async {
      final u = req.url.toString();
      seen?.add(u);
      return _handle(u, build);
    });

Future<http.Response> _handle(String u, int build) async {
      if (u == 'https://api.github.com/repos/abhijithvijayan/opendash/releases/latest') {
        return http.Response(
            jsonEncode({
              'assets': [
                {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/o.json'},
                {'name': 'o.apk', 'browser_download_url': 'https://dl/o.apk'},
              ],
            }),
            200);
      }
      if (u == 'https://dl/o.json') {
        return http.Response(jsonEncode({'version': '0.2.1', 'build': build, 'apk': 'o.apk', 'sha256': 'ab'}), 200);
      }
      return http.Response('nope', 404);
}

const _sentinel = Release(version: '', build: -1, sha256: '', apkUrl: '', apkName: '');

Future<Prefs> _prefs({bool notify = true}) async {
  SharedPreferences.setMockInitialValues({});
  final p = Prefs(await SharedPreferences.getInstance());
  await p.setRecents([const Recent('h', build: 2000)]);
  if (!notify) await p.setNotifyUpdates(false);
  return p;
}

void main() {
  test('a new version of a theme this app sent, from a source, is told of too', () async {
    final prefs = await _prefs();
    final pair = await Ed25519().newKeyPair();
    final key = base64.encode((await pair.extractPublicKey()).bytes);
    const index = 'https://themes.example.org/index.json';
    final body = jsonEncode({'format': 1, 'name': 'Dusk', 'issued': 2, 'packs': [
      {'id': 'dusk', 'version': 2, 'name': 'Dusk', 'sha256': 'a' * 64, 'bytes': 9, 'url': 'dusk.odtheme'},
    ]});
    final sig = base64.encode((await Ed25519().sign(utf8.encode(body), keyPair: pair)).bytes);
    final book = StoreBook(prefs);
    await book.saveSources([StoredSource(url: index, key: key, name: 'Dusk')]);
    await book.recordSent('h', [SentPack(space: spaceOf(key), id: 'dusk', version: 1, sha256: 'b' * 64, name: 'Dusk')]);
    final client = MockClient((req) async => switch (req.url.toString()) {
          index => http.Response(body, 200),
          '$index.sig' => http.Response(sig, 200),
          final u => _handle(u, 2041),
        });
    final told = <String>[];
    await runUpdateCheck(prefs: prefs, client: client, notify: (t, b) async => told.add(t));
    expect(told, contains('A new version of Dusk'));
  });

  test('notifies once for a newer release and records it', () async {
    final prefs = await _prefs();
    final sent = <String>[];
    expect(await runUpdateCheck(prefs: prefs, client: _client(), notify: (t, b) async => sent.add(t)), isTrue);
    expect(sent, ['OpenDash 0.2.1 is available']);
    expect(updateNoteOf(sent.single), UpdateNote.openDash, reason: 'taken away by its kind once installed');
    expect(prefs.lastNotifiedOpenDash, 2041);
    await runUpdateCheck(prefs: prefs, client: _client(), notify: (t, b) async => sent.add(t));
    expect(sent.length, 1);
  });

  test('the newest OpenDash found goes on to the delivery after the notices', () async {
    final prefs = await _prefs();
    final order = <String>[];
    await runUpdateCheck(
      prefs: prefs,
      client: _client(),
      notify: (t, b) async => order.add(t),
      deliver: (r) async => order.add('deliver ${r?.build}'),
    );
    expect(order.last, 'deliver 2041');
    final offline = MockClient((_) async => throw const SocketException('down'));
    Release? got = _sentinel;
    await runUpdateCheck(prefs: prefs, client: offline, notify: (_, _) async {}, deliver: (r) async => got = r);
    expect(got, isNull, reason: 'a held build may still be delivered when the check fails');
  });

  test('notifyUpdates=false never notifies', () async {
    final prefs = await _prefs(notify: false);
    final sent = <String>[];
    expect(await runUpdateCheck(prefs: prefs, client: _client(), notify: (t, b) async => sent.add(t)), isTrue);
    expect(sent, isEmpty);
  });

  test('before OpenDash is installed, one reminder per release to finish setting up', () async {
    for (final recents in [<Recent>[], [const Recent('scooter', build: 0)]]) {
      final prefs = await _prefs();
      await prefs.setRecents(recents);
      final sent = <String>[];
      final bodies = <String>[];
      Future<void> note(String title, String body) async {
        sent.add(title);
        bodies.add(body);
      }

      await runUpdateCheck(prefs: prefs, client: _client(), notify: note);
      expect(sent, ['OpenDash 0.2.1 is ready for your scooter']);
      expect(updateNoteOf(sent.single), UpdateNote.openDash);
      expect(bodies.single, 'Open the companion to finish setting it up.');
      await runUpdateCheck(prefs: prefs, client: _client(), notify: note);
      expect(sent, hasLength(1), reason: 'not again for the same release');
      await runUpdateCheck(prefs: prefs, client: _client(build: 2050), notify: note);
      expect(sent, hasLength(2), reason: 'a new release reminds once more');
    }
  });

  test('not newer than installed does not notify', () async {
    final prefs = await _prefs();
    final sent = <String>[];
    await runUpdateCheck(prefs: prefs, client: _client(build: 2000), notify: (t, b) async => sent.add(t));
    expect(sent, isEmpty);
  });

  test('dev build (kCompanionBuild==0) skips the companion channel entirely', () async {
    final prefs = await _prefs();
    final seen = <String>[];
    final sent = <String>[];
    await runUpdateCheck(prefs: prefs, client: _client(seen: seen), notify: (t, b) async => sent.add(t));
    expect(seen.any((u) => u.contains('opendash-companion')), isFalse);
    expect(sent.any((t) => t.contains('Companion')), isFalse);
  });

  test('on the beta channel it asks for the newest releases, pre-releases included', () async {
    final prefs = await _prefs();
    await prefs.setBetaUpdates(true);
    final seen = <String>[];
    final sent = <String>[];
    final client = MockClient((req) async {
      final u = req.url.toString();
      seen.add(u);
      if (u == 'https://api.github.com/repos/abhijithvijayan/opendash/releases?per_page=5') {
        return http.Response(
            jsonEncode([
              {
                'prerelease': true,
                'assets': [
                  {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/b.json'},
                  {'name': 'b.apk', 'browser_download_url': 'https://dl/b.apk'},
                ],
              },
            ]),
            200);
      }
      if (u == 'https://dl/b.json') {
        return http.Response(jsonEncode({'version': '0.3.0-beta.1', 'build': 2045, 'apk': 'b.apk', 'sha256': 'ab'}), 200);
      }
      return http.Response('nope', 404);
    });
    await runUpdateCheck(prefs: prefs, client: client, notify: (t, b) async => sent.add(t));
    expect(seen.first, 'https://api.github.com/repos/abhijithvijayan/opendash/releases?per_page=5');
    expect(sent, ['OpenDash 0.3.0-beta.1 is available']);
  });

  test('a failed OpenDash fetch notifies nothing and still returns true', () async {
    final prefs = await _prefs();
    final sent = <String>[];
    final client = MockClient((_) async => http.Response('nope', 404));
    expect(await runUpdateCheck(prefs: prefs, client: client, notify: (t, b) async => sent.add(t)), isTrue);
    expect(sent, isEmpty);
  });

  group('new apps', () {
    const dir = 'test/fixtures/catalog';
    String fx(String n) => File('$dir/$n').readAsStringSync();
    final key = fx('test_key.pub.b64').trim();
    tearDown(CompanionCatalog.resetForTest);

    // A scooter on an OpenDash that reads the list, 40100.
    Future<Prefs> scooter({bool notify = true, int build = 40100}) async {
      final p = await _prefs(notify: notify);
      await p.setRecents([Recent('h', build: build)]);
      return p;
    }

    // Serves the signed list [name] beside the usual release files.
    MockClient serve(String name, {List<String>? urls, int build = 40100}) =>
        MockClient((req) async {
          final u = req.url.toString();
          urls?.add(u);
          if (u == kCatalogUrl) return http.Response(fx('$name.json'), 200);
          if (u == '$kCatalogUrl.sig') return http.Response(fx('$name.json.sig'), 200);
          return _handle(u, build);
        });

    // Every app of offered.json that a rider on build 40100 can install.
    const offered = [
      'android-auto',
      'carplay',
      'brave',
      'browser',
      'maps',
      'newpipe',
      'weather',
      'localsend',
      'file-manager',
      'terminal',
      'ota-shield',
      'zzz',
      'theme:apex',
    ];

    Future<List<String>> check(Prefs prefs, String list, {bool catalogOffers = true}) async {
      final sent = <String>[];
      await runUpdateCheck(
        prefs: prefs,
        client: serve(list),
        notify: (t, b) async => sent.add('$t|$b'),
        catalogKey: key,
        catalogOffers: catalogOffers,
      );
      return sent;
    }

    test('first run notifies nothing and seeds seen', () async {
      final prefs = await scooter();
      expect(await check(prefs, 'offered'), isEmpty);
      expect(prefs.seenItemIds, unorderedEquals(offered));
    });

    test('added app notifies once', () async {
      final prefs = await scooter();
      await prefs.setSeenItemIds(offered.where((i) => i != 'zzz').toList());
      expect(await check(prefs, 'offered'), [
        'New in OpenDash: Zzz|Install from Apps on your scooter.',
      ]);
      expect(await check(prefs, 'offered'), isEmpty);
    });

    test('an unofficial build announces no app, and counts it as seen', () async {
      final prefs = await scooter();
      await prefs.setSeenItemIds(offered.where((i) => i != 'zzz').toList());
      expect(await check(prefs, 'offered', catalogOffers: false), isEmpty);
      expect(prefs.seenItemIds, contains('zzz'));
    });

    test('un-hidden app notifies', () async {
      final prefs = await scooter();
      await prefs.setSeenItemIds(
        offered.where((i) => i != 'ota-shield').toList(),
      );
      expect(
        (await check(prefs, 'offered')).single,
        startsWith('New in OpenDash: OTA Shield|'),
      );
    });

    test('two new apps: one notification naming both', () async {
      final prefs = await scooter();
      await prefs.setSeenItemIds(
        offered.where((i) => i != 'ota-shield' && i != 'zzz').toList(),
      );
      expect(await check(prefs, 'offered'), [
        'New in OpenDash: OTA Shield, Zzz|Install from Apps on your scooter.',
      ]);
    });

    test("too new for the scooter's OpenDash: no notice", () async {
      final prefs = await scooter();
      await prefs.setSeenItemIds(offered.where((i) => i != 'zzz').toList());
      expect(await check(prefs, 'too_new'), isEmpty);
    });

    test('a notify that throws loses nothing: the next run still announces', () async {
      final prefs = await scooter();
      await prefs.setSeenItemIds(offered.where((i) => i != 'zzz').toList());
      final sent = <String>[];
      var fail = true;
      Future<void> notify(String t, String b) async {
        if (fail && t.startsWith('New in')) throw StateError('no notifications');
        sent.add(t);
      }

      final ok = await runUpdateCheck(prefs: prefs, client: serve('offered', build: 40141), notify: notify, catalogKey: key);
      expect(ok, isTrue, reason: 'the app notice cannot fail the release check');
      expect(sent, ['OpenDash 0.2.1 is available'], reason: 'release notices still go out');
      fail = false;
      await runUpdateCheck(prefs: prefs, client: serve('offered', build: 40141), notify: notify, catalogKey: key);
      expect(sent.last, 'New in OpenDash: Zzz');
      expect(prefs.seenItemIds, contains('zzz'));
    });

    test('notifications off: no fetch', () async {
      final prefs = await scooter(notify: false);
      final urls = <String>[];
      await runUpdateCheck(
        prefs: prefs,
        client: serve('offered', urls: urls),
        notify: (t, b) async {},
        catalogKey: key,
      );
      expect(urls, isEmpty);
      expect(prefs.seenItemIds, isNull);
    });

    test(
      'newAppIds: only what the OpenDash seen can show; one older than the list shows what it was built with',
      () {
        final doc = CatalogDoc(
          schema: 1,
          issued: 1,
          apps: [
            {'id': 'maps', 'name': 'Maps', 'package': 'p.maps', 'tile': 'Maps'},
            {'id': 'ota-shield', 'name': 'OTA Shield', 'package': 'p.shield', 'tile': 'OTA Shield'},
            {'id': 'a', 'name': 'A', 'package': 'p.a', 'tile': 'A'},
            {
              'id': 'b',
              'name': 'B',
              'package': 'p.b',
              'tile': 'B',
              'minOpenDash': kFirstCatalogBuild + 5,
            },
            {
              'id': 'c',
              'name': 'C',
              'package': 'p.c',
              'tile': 'C',
              'revoked': true,
            },
          ],
        );
        expect(newAppIds(const [], doc, 0), {'maps'}, reason: 'no scooter seen: what every OpenDash has');
        expect(newAppIds(const [], doc, kFirstCatalogBuild - 1), {'maps'}, reason: 'it hides OTA Shield, and has no A');
        expect(newAppIds(const [], doc, kFirstCatalogBuild), {'maps', 'ota-shield', 'a'});
        expect(newAppIds(const [], doc, kFirstCatalogBuild + 5), {'maps', 'ota-shield', 'a', 'b'});
        expect(newAppIds(null, doc, kFirstCatalogBuild + 5), isEmpty);
      },
    );

    test('newAppIds: an entry on a channel no build knows is dropped on its own', () {
      final doc = CatalogDoc(
        schema: 1,
        issued: 1,
        apps: [
          {'id': 'a', 'name': 'A', 'package': 'p.a', 'tile': 'A'},
          {'id': 'odd', 'name': 'Odd', 'package': 'p.odd', 'tile': 'Odd', 'channel': 'nightly'},
        ],
      );
      expect(newAppIds(const [], doc, kFirstCatalogBuild), {'a'});
    });

    // A rider on the given channel (null: none picked here) whose seen set is [seen].
    Future<Prefs> rider({bool? beta, List<String>? seen}) async {
      final p = await scooter();
      if (beta != null) await p.setBetaUpdates(beta);
      if (seen != null) await p.setSeenItemIds(seen);
      return p;
    }

    const themeBody = 'Try it in Settings → Display on your scooter.';
    final stableSeen = offered;

    test('seen migration keeps apps and seeds themes silently', () async {
      // What an older build stored: app ids, under the old key.
      SharedPreferences.setMockInitialValues({'flutter.seen_app_ids': offered.where((i) => i != 'zzz').toList()});
      final prefs = Prefs(await SharedPreferences.getInstance());
      await prefs.setRecents([const Recent('h', build: 40100)]);
      await prefs.setBetaUpdates(true);
      expect(prefs.seenItemIds, isNotNull, reason: 'the stored apps carry over');
      final sent = await check(prefs, 'channels');
      expect(sent, isEmpty, reason: 'Nova and Apex were already there: not announced');
      expect(prefs.seenItemIds, containsAll(['theme:apex', 'theme:nova', 'weather']));
      expect(prefs.seenItemIds, isNot(contains('zzz')));
    });

    test('a beta theme is announced only to beta riders', () async {
      final stable = await rider(beta: false, seen: stableSeen);
      expect(await check(stable, 'channels'), isEmpty);
      expect(stable.seenItemIds, isNot(contains('theme:nova')));
      final beta = await rider(beta: true, seen: stableSeen);
      expect(await check(beta, 'channels'), ['New in OpenDash: Nova theme|$themeBody']);
      expect(beta.seenItemIds, contains('theme:nova'));
    });

    test('beta to stable is announced to stable riders, not again to beta riders', () async {
      final beta = await rider(beta: true, seen: [...stableSeen, 'theme:nova']);
      expect(await check(beta, 'graduated'), isEmpty, reason: 'beta riders already have both');
      final stable = await rider(beta: false, seen: stableSeen.where((i) => i != 'weather').toList());
      expect(await check(stable, 'graduated'), [
        'New in OpenDash: Weather, Nova theme|On your scooter: Apps and Settings → Display.',
      ]);
    });

    test('a withdrawn, an unknown-channel, a too-new theme and Classic are never announced', () async {
      final prefs = await rider(beta: true, seen: stableSeen);
      await check(prefs, 'channels');
      expect(
        prefs.seenItemIds!.where((i) => i.startsWith('theme:')),
        unorderedEquals(['theme:apex', 'theme:nova']),
      );
    });

    test('an app alone keeps the app body', () async {
      final prefs = await rider(beta: true, seen: [...stableSeen, 'theme:nova'].where((i) => i != 'weather').toList());
      expect(await check(prefs, 'channels'), ['New in OpenDash: Weather|Install from Apps on your scooter.']);
    });

    test('a fresh install seeds at build 0; the first scooter then announces nothing, a later item does', () async {
      final prefs = await _prefs();
      await prefs.setRecents([]);
      await prefs.setBetaUpdates(true);
      expect(await check(prefs, 'channels'), isEmpty, reason: 'no scooter yet');
      await prefs.setRecents([const Recent('h', build: 40100)]);
      expect(await check(prefs, 'channels'), isEmpty, reason: 'what the scooter shows was always there');
      expect(prefs.seenItemIds, containsAll(['weather', 'theme:apex', 'theme:nova']));
      expect(prefs.seenItemIds, isNot(contains('theme:mono')));
      expect(await check(prefs, 'channels'), isEmpty);
      await prefs.setSeenItemIds(prefs.seenItemIds!.where((i) => i != 'theme:nova').toList());
      expect(await check(prefs, 'channels'), ['New in OpenDash: Nova theme|$themeBody']);
    });

    test('a worker with no companion pick uses the channel the scooter last reported', () async {
      final prefs = await rider(seen: stableSeen);
      expect(prefs.betaUpdates, isNull);
      expect(await check(prefs, 'channels'), isEmpty, reason: 'stable by default');
      await prefs.setLastScooterBeta(true);
      expect(await check(prefs, 'channels'), ['New in OpenDash: Nova theme|$themeBody']);
    });

    test('a scooter on an OpenDash older than the list is told nothing it cannot show; once updated, what it gained', () async {
      // The release notice for 40100 aside.
      Future<List<String>> apps(Prefs p) async => [for (final t in await check(p, 'offered')) if (t.startsWith('New in')) t];
      final prefs = await scooter(build: 40000);
      expect(await apps(prefs), isEmpty, reason: 'first run');
      expect(prefs.seenItemIds, unorderedEquals(offered.where((i) => i != 'ota-shield' && i != 'zzz')));
      expect(await apps(prefs), isEmpty, reason: 'OpenDash 0.4.0 shows neither OTA Shield nor Zzz');
      await prefs.setRecents([const Recent('h', build: 40100)]);
      expect(await check(prefs, 'offered'), ['New in OpenDash: OTA Shield, Zzz|Install from Apps on your scooter.']);
    });
  });
}
