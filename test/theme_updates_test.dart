import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/store/catalog_theme_keys.dart';
import 'package:opendash_companion/store/sources.dart';
import 'package:opendash_companion/store/store_book.dart';
import 'package:opendash_companion/store/theme_updates.dart';
import 'package:shared_preferences/shared_preferences.dart';

const url = 'https://themes.example.org/index.json';

Map<String, Object?> entry(String id, int version) => {
      'id': id,
      'version': version,
      'name': id[0].toUpperCase() + id.substring(1),
      'sha256': '${version % 10}' * 64,
      'bytes': 10,
      'url': '$id-$version.odtheme',
    };

String index(int issued, List<Map<String, Object?>> packs) => jsonEncode({'format': 1, 'name': 'Dusk Themes', 'issued': issued, 'packs': packs});

void main() {
  const key = 'ScWXCRct9cQ/jSX+j3wihxKxsMzxtMcyZkIURuHXmBA=';
  final space = spaceOf(key);
  late StoreBook book;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    book = StoreBook(Prefs(await SharedPreferences.getInstance()));
  });

  StoredSource source(String json) => StoredSource(url: url, key: key, name: 'Dusk Themes', issued: 1, indexJson: json);
  SentPack sent(String id, int v) => SentPack(space: space, id: id, version: v, sha256: 'x', name: id);

  test('a higher version of a pack sent to a scooter is an update; the same or lower is not', () {
    final s = source(index(2, [entry('dusk', 3), entry('dawn', 1), entry('noon', 4)]));
    final u = updatesFor({'aa': {'$space/dusk': sent('dusk', 2), '$space/dawn': sent('dawn', 1)}}, [s], CatalogThemeKeys.none);
    expect(u.map((x) => '${x.pack.id}@${x.pack.version}'), ['dusk@3']);
    expect(u.single.announceKey, '$space/dusk@3');
  });

  test('two scooters on different versions: one update, from the oldest', () {
    final s = source(index(2, [entry('dusk', 3)]));
    final u = updatesFor({'aa': {'$space/dusk': sent('dusk', 2)}, 'bb': {'$space/dusk': sent('dusk', 1)}}, [s], CatalogThemeKeys.none);
    expect(u.single.sent.version, 1);
  });

  test('none from a flagged source, none of a withdrawn pack', () {
    final s = source(index(2, [entry('dusk', 3)]));
    final sentMap = {'aa': {'$space/dusk': sent('dusk', 2)}};
    final flagged = CatalogThemeKeys(flagged: [FlaggedSource(key: key, reason: 'bad', severity: 'warn')]);
    expect(updatesFor(sentMap, [s], flagged), isEmpty);
    final withdrawn = CatalogThemeKeys(withdrawn: [WithdrawnPack(space: space, id: 'dusk', message: 'no')]);
    expect(updatesFor(sentMap, [s], withdrawn), isEmpty);
  });

  test('a flag is asked about until kept; a remove flag again after 30 days', () async {
    final s = source(index(1, []));
    final warn = CatalogThemeKeys(flagged: [FlaggedSource(url: url, reason: 'odd', severity: 'warn')]);
    final remove = CatalogThemeKeys(flagged: [FlaggedSource(url: url, reason: 'odd', severity: 'remove')]);
    final now = DateTime(2026, 12, 8);
    expect(flagToAsk(s, warn, book, now), isNotNull);
    await book.keepFlagged(s.sourceId, 'odd', now.millisecondsSinceEpoch);
    expect(flagToAsk(s, warn, book, now.add(const Duration(days: 300))), isNull);
    expect(flagToAsk(s, remove, book, now.add(const Duration(days: 29))), isNull);
    expect(flagToAsk(s, remove, book, now.add(const Duration(days: 31))), isNotNull);
    expect(flagToAsk(s, CatalogThemeKeys.none, book, now), isNull);
  });

  test('the background check fetches, keeps, and tells once of each new version', () async {
    final pair = await Ed25519().newKeyPair();
    final pub = base64.encode((await pair.extractPublicKey()).bytes);
    final pubSpace = spaceOf(pub);
    var body = index(5, [entry('dusk', 3)]);
    Future<String> sig() async => base64.encode((await Ed25519().sign(utf8.encode(body), keyPair: pair)).bytes);
    var signature = await sig();
    final client = MockClient((r) async => r.url.toString().endsWith('.sig') ? http.Response(signature, 200) : http.Response(body, 200));
    await book.saveSources([StoredSource(url: url, key: pub, name: 'Dusk Themes', issued: 1)]);
    await book.recordSent('aa', [SentPack(space: pubSpace, id: 'dusk', version: 2, sha256: 'x', name: 'Dusk')]);
    final told = <String>[];
    Future<void> notify(String title, String _) async => told.add(title);

    await announceThemeUpdates(book, client, CatalogThemeKeys.none, notify);
    expect(told, ['A new version of Dusk']);
    expect(book.sources.single.issued, 5);
    await announceThemeUpdates(book, client, CatalogThemeKeys.none, notify);
    expect(told, hasLength(1), reason: 'told once');

    body = index(6, [entry('dusk', 4)]);
    signature = await sig();
    await announceThemeUpdates(book, client, CatalogThemeKeys.none, notify);
    expect(told, hasLength(2));
  });
}
