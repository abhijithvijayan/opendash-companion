import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/releases/update_worker.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/state/prefs.dart';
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

Future<Prefs> _prefs({bool notify = true}) async {
  SharedPreferences.setMockInitialValues({});
  final p = Prefs(await SharedPreferences.getInstance());
  await p.setRecents([const Recent('h', build: 2000)]);
  if (!notify) await p.setNotifyUpdates(false);
  return p;
}

void main() {
  test('notifies once for a newer release and records it', () async {
    final prefs = await _prefs();
    final sent = <String>[];
    expect(await runUpdateCheck(prefs: prefs, client: _client(), notify: (t, b) async => sent.add(t)), isTrue);
    expect(sent, ['OpenDash 0.2.1 is available']);
    expect(prefs.lastNotifiedOpenDash, 2041);
    await runUpdateCheck(prefs: prefs, client: _client(), notify: (t, b) async => sent.add(t));
    expect(sent.length, 1);
  });

  test('notifyUpdates=false never notifies', () async {
    final prefs = await _prefs(notify: false);
    final sent = <String>[];
    expect(await runUpdateCheck(prefs: prefs, client: _client(), notify: (t, b) async => sent.add(t)), isTrue);
    expect(sent, isEmpty);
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

    // Serves the signed list [name] beside the usual release files.
    MockClient serve(String name, {List<String>? urls, int build = 2000}) =>
        MockClient((req) async {
          final u = req.url.toString();
          urls?.add(u);
          if (u == kCatalogUrl) return http.Response(fx('$name.json'), 200);
          if (u == '$kCatalogUrl.sig') return http.Response(fx('$name.json.sig'), 200);
          return _handle(u, build);
        });

    // Every app of offered.json that a rider on build 2000 can install.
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
    ];

    Future<List<String>> check(Prefs prefs, String list) async {
      final sent = <String>[];
      await runUpdateCheck(
        prefs: prefs,
        client: serve(list),
        notify: (t, b) async => sent.add('$t|$b'),
        catalogKey: key,
      );
      return sent;
    }

    test('first run notifies nothing and seeds seen', () async {
      final prefs = await _prefs();
      expect(await check(prefs, 'offered'), isEmpty);
      expect(prefs.seenAppIds, unorderedEquals(offered));
    });

    test('added app notifies once', () async {
      final prefs = await _prefs();
      await prefs.setSeenAppIds(offered.where((i) => i != 'zzz').toList());
      expect(await check(prefs, 'offered'), [
        'New in OpenDash: Zzz|Install from Apps on your scooter.',
      ]);
      expect(await check(prefs, 'offered'), isEmpty);
    });

    test('un-hidden app notifies', () async {
      final prefs = await _prefs();
      await prefs.setSeenAppIds(
        offered.where((i) => i != 'ota-shield').toList(),
      );
      expect(
        (await check(prefs, 'offered')).single,
        startsWith('New in OpenDash: OTA Shield|'),
      );
    });

    test('two new apps: one notification naming both', () async {
      final prefs = await _prefs();
      await prefs.setSeenAppIds(
        offered.where((i) => i != 'ota-shield' && i != 'zzz').toList(),
      );
      expect(await check(prefs, 'offered'), [
        'New in OpenDash: OTA Shield, Zzz|Install from Apps on your scooter.',
      ]);
    });

    test("too new for the scooter's OpenDash: no notice", () async {
      final prefs = await _prefs();
      await prefs.setSeenAppIds(offered.where((i) => i != 'zzz').toList());
      expect(await check(prefs, 'too_new'), isEmpty);
    });

    test('a notify that throws loses nothing: the next run still announces', () async {
      final prefs = await _prefs();
      await prefs.setSeenAppIds(offered.where((i) => i != 'zzz').toList());
      final sent = <String>[];
      var fail = true;
      Future<void> notify(String t, String b) async {
        if (fail && t.startsWith('New in')) throw StateError('no notifications');
        sent.add(t);
      }

      final ok = await runUpdateCheck(prefs: prefs, client: serve('offered', build: 2041), notify: notify, catalogKey: key);
      expect(ok, isTrue, reason: 'the app notice cannot fail the release check');
      expect(sent, ['OpenDash 0.2.1 is available'], reason: 'release notices still go out');
      fail = false;
      await runUpdateCheck(prefs: prefs, client: serve('offered', build: 2041), notify: notify, catalogKey: key);
      expect(sent.last, 'New in OpenDash: Zzz');
      expect(prefs.seenAppIds, contains('zzz'));
    });

    test('notifications off: no fetch', () async {
      final prefs = await _prefs(notify: false);
      final urls = <String>[];
      await runUpdateCheck(
        prefs: prefs,
        client: serve('offered', urls: urls),
        notify: (t, b) async {},
        catalogKey: key,
      );
      expect(urls, isEmpty);
      expect(prefs.seenAppIds, isNull);
    });

    test(
      'newAppIds: a scooter never seen counts only apps with no minimum',
      () {
        final doc = CatalogDoc(
          schema: 1,
          issued: 1,
          apps: [
            {'id': 'a', 'name': 'A', 'package': 'p.a', 'tile': 'A'},
            {
              'id': 'b',
              'name': 'B',
              'package': 'p.b',
              'tile': 'B',
              'minOpenDash': 5,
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
        expect(newAppIds(const [], doc, 0), {'a'});
        expect(newAppIds(const [], doc, 5), {'a', 'b'});
        expect(newAppIds(null, doc, 5), isEmpty);
      },
    );
  });
}
