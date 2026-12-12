import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/state/theme_store.dart';
import 'package:opendash_companion/store/catalog_theme_keys.dart';
import 'package:opendash_companion/store/sources.dart';
import 'package:opendash_companion/store/store_book.dart';
import 'package:opendash_companion/store/theme_updates.dart';
import 'package:shared_preferences/shared_preferences.dart';

const index = 'https://dusk.example.org/themes/index.json';
const key = 'ScWXCRct9cQ/jSX+j3wihxKxsMzxtMcyZkIURuHXmBA=';

/// The same source as [index], written the ways riders and links write it.
const variants = [
  'https://dusk.example.org/themes/index.json',
  'https://dusk.example.org/themes/',
  'https://dusk.example.org/themes',
  'https://DUSK.Example.ORG/themes/index.json',
  'HTTPS://dusk.example.org/themes/index.json',
  'https://dusk.example.org:443/themes/index.json',
  'https://dusk.example.org/themes/index.json#key=abc',
  'https://dusk.example.org/themes/./index.json',
  'https://dusk.example.org/themes/x/../index.json',
  ' https://dusk.example.org/themes/index.json ',
  'https://dusk.example.org/themes/index.json?',
];

void main() {
  group('a source address', () {
    for (final v in variants) {
      test('"$v" is the source at $index', () {
        expect(normalizeSourceUrl(v), index);
        expect(sameSourceUrl(v, index), isTrue);
      });
    }

    test('a host alone names its index.json', () {
      expect(normalizeSourceUrl('https://dusk.example.org'), 'https://dusk.example.org/index.json');
      expect(normalizeSourceUrl('https://dusk.example.org/'), 'https://dusk.example.org/index.json');
    });

    test('a list under another name, another path, port, query or host is another source', () {
      expect(normalizeSourceUrl('https://dusk.example.org/themes/list.json'), 'https://dusk.example.org/themes/list.json');
      for (final other in [
        'https://dusk.example.org/themes/list.json',
        'https://dusk.example.org/Themes/index.json',
        'https://dusk.example.org/other/index.json',
        'https://dusk.example.org:8443/themes/index.json',
        'https://dusk.example.org/themes/index.json?v=2',
        'https://dawn.example.org/themes/index.json',
      ]) {
        expect(sameSourceUrl(other, index), isFalse, reason: other);
      }
    });

    test('what is not a source address stays refused', () {
      for (final bad in ['http://dusk.example.org/index.json', 'https://me:pw@dusk.example.org/index.json', 'ftp://x/index.json', 'dusk.example.org', '']) {
        expect(normalizeSourceUrl(bad), isNull, reason: bad);
      }
    });

    test('a shared link names its source as one address', () {
      for (final v in variants.map((v) => v.trim()).where((v) => !v.contains('#'))) {
        expect(parseSourceLink(sourceLinkOf(url: v, key: key))?.url, index, reason: v);
        expect(parseSourceLink('$v#key=${Uri.encodeQueryComponent(key)}')?.url, index, reason: v);
        expect(parseSourceLink(v, key: key)?.url, index, reason: v);
      }
      expect(parseSourceLink('opendash-source:?url=https://DUSK.example.org:443/themes/&key=${Uri.encodeComponent(key)}')?.url, index);
    });

    test("a key whose '+' a link carried unescaped still reads", () {
      expect(key, contains('+'));
      expect(parseSourceLink('$index#key=$key')?.key, key);
      expect(parseSourceLink('opendash-source:?url=$index&key=$key')?.key, key);
    });

    test('a stored source is at its address however either is written', () {
      const s = StoredSource(url: 'https://Dusk.example.org/themes/', key: key, name: 'Dusk');
      expect(s.isAt(index, key), isTrue);
      expect(s.isAt('https://dusk.example.org/themes', key), isTrue);
      expect(s.isAt(index, 'T9OCKOx82z9bl87vwpSic6yQPlp8OdBWdaZzHdX2ZUU='), isFalse);
    });

    test('the gallery is the gallery at any spelling of its address', () {
      final key = normalizeKey(kGalleryKey)!;
      expect(isGallery(StoredSource(url: kGalleryUrl.replaceFirst('index.json', ''), key: key, name: '')), isTrue);
      final g = Uri.parse(kGalleryUrl);
      expect(isGallery(StoredSource(url: g.replace(host: g.host.toUpperCase(), port: 443).toString(), key: key, name: '')), isTrue);
    });

    test('a flag or a recommendation by address holds at any spelling of it', () {
      final flag = FlaggedSource(url: 'https://dusk.example.org/themes/', reason: 'bad', severity: 'warn');
      expect(flag.matches(index, 'T9OCKOx82z9bl87vwpSic6yQPlp8OdBWdaZzHdX2ZUU='), isTrue);
      expect(flag.matches('https://DUSK.example.org/themes', 'x'), isTrue);
      const keys = CatalogThemeKeys(recommended: [RecommendedSource(name: 'Dusk', url: 'https://dusk.example.org/themes', key: key, blurb: '')]);
      expect(keys.recommends(index, key), isTrue);
      expect(keys.recommends(index, 'T9OCKOx82z9bl87vwpSic6yQPlp8OdBWdaZzHdX2ZUU='), isFalse);
    });
  });

  group('adding a source', () {
    late SimpleKeyPair pair;
    late String publicKey;
    late List<String> asked;
    late ProviderContainer c;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      pair = await Ed25519().newKeyPair();
      publicKey = base64.encode((await pair.extractPublicKey()).bytes);
      asked = [];
      final body = utf8.encode(jsonEncode({'format': 1, 'name': 'Dusk Themes', 'issued': 3, 'packs': <Object?>[]}));
      final sig = base64.encode((await Ed25519().sign(body, keyPair: pair)).bytes);
      final client = MockClient((r) async {
        asked.add(r.url.toString());
        return switch (r.url.path) {
          '/themes/index.json' || '/mirror/index.json' => http.Response.bytes(body, 200),
          '/themes/index.json.sig' || '/mirror/index.json.sig' => http.Response(sig, 200),
          _ => http.Response('', 404),
        };
      });
      c = ProviderContainer(overrides: [
        prefsProvider.overrideWithValue(Prefs(await SharedPreferences.getInstance())),
        httpProvider.overrideWithValue(client),
      ]);
      addTearDown(c.dispose);
    });

    List<StoredSource> mine() => [for (final s in c.read(sourcesProvider).sources) if (!isGallery(s)) s];

    test('is kept at its address as one source writes it, and fetched from there', () async {
      final why = await c.read(sourcesProvider.notifier).add((url: 'https://DUSK.example.org:443/themes/', key: publicKey, name: null));
      expect(why, isNull);
      expect(mine().single.url, index);
      expect(mine().single.name, 'Dusk Themes');
      expect(asked, [index, '$index.sig']);
    });

    test('the same address written another way, with the same key, is the same source', () async {
      final n = c.read(sourcesProvider.notifier);
      expect(await n.add((url: index, key: publicKey, name: null)), isNull);
      for (final v in variants) {
        asked.clear();
        expect(await n.add((url: v, key: publicKey, name: null)), 'That source is already here.', reason: v);
        expect(asked, isEmpty, reason: v);
      }
      expect(mine(), hasLength(1));
    });

    test('a source kept before this app wrote addresses one way still counts as here', () async {
      await StoreBook(c.read(prefsProvider)).saveSources([StoredSource(url: 'https://Dusk.example.org/themes/', key: publicKey, name: 'Dusk')]);
      c.invalidate(sourcesProvider);
      expect(await c.read(sourcesProvider.notifier).add((url: index, key: publicKey, name: null)), 'That source is already here.');
      expect(mine(), hasLength(1));
    });

    test('two taps while the list is fetched add it once', () async {
      final n = c.read(sourcesProvider.notifier);
      final both = await Future.wait([n.add((url: index, key: publicKey, name: null)), n.add((url: '$index#x', key: publicKey, name: null))]);
      expect(both.whereType<String>(), ['That source is already here.']);
      expect(mine(), hasLength(1));
    });

    test("the same publisher's key at a second address is a second source: a mirror of the same list", () async {
      final n = c.read(sourcesProvider.notifier);
      expect(await n.add((url: index, key: publicKey, name: null)), isNull);
      expect(await n.add((url: 'https://dusk.example.org/mirror/', key: publicKey, name: null)), isNull);
      expect(mine().map((s) => s.url), [index, 'https://dusk.example.org/mirror/index.json']);
    });

    test('the same address with another key is refused by its signature, not as a duplicate', () async {
      final n = c.read(sourcesProvider.notifier);
      expect(await n.add((url: index, key: publicKey, name: null)), isNull);
      final other = base64.encode((await (await Ed25519().newKeyPair()).extractPublicKey()).bytes);
      expect(await n.add((url: 'https://dusk.example.org/themes', key: other, name: null)), contains('not signed'));
      expect(mine(), hasLength(1));
    });
  });
}
