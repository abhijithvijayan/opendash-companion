import 'dart:convert';

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/store/catalog_theme_keys.dart';
import 'package:opendash_companion/store/pack_handoff.dart';
import 'package:opendash_companion/ui/open_pack_screen.dart';

const key = 'ScWXCRct9cQ/jSX+j3wihxKxsMzxtMcyZkIURuHXmBA=';
const url = 'https://themes.example.org/index.json';
final sha = 'a' * 64;

CatalogThemeKeys parse(Map<String, Object?> j) => CatalogThemeKeys.parse(jsonEncode({'schema': 1, 'issued': 1, 'apps': [], ...j}));

void main() {
  test('a catalogue without the keys, or not one at all, has none', () {
    for (final k in [parse({}), CatalogThemeKeys.parse(null), CatalogThemeKeys.parse('{'), CatalogThemeKeys.parse('[]')]) {
      expect([k.recommended, k.flagged, k.withdrawn], [isEmpty, isEmpty, isEmpty]);
    }
  });

  test('themeSources: recommended sources, each read on its own', () {
    final k = parse({
      'themeSources': [
        {'name': 'Dusk Themes', 'url': url, 'key': key, 'blurb': 'Night skies'},
        {'name': 'No key', 'url': url},
        {'name': 'Plain', 'url': 'http://themes.example.org/index.json', 'key': key},
        {'url': url, 'key': key},
        'junk',
      ],
    });
    final r = k.recommended.single;
    expect([r.name, r.url, r.key, r.blurb], ['Dusk Themes', url, key, 'Night skies']);
    expect(k.recommends(url, key), isTrue);
    expect(k.recommends(url, 'other'), isFalse);
  });

  test('flaggedThemeSources: by key or address, with a reason; severity warn unless remove', () {
    final k = parse({
      'flaggedThemeSources': [
        {'key': key, 'reason': 'Pictures that look like warnings', 'severity': 'remove'},
        {'url': 'https://bad.example.org/index.json', 'reason': 'Gone rogue'},
        {'key': key},
        {'url': 'nope', 'reason': 'x'},
      ],
    });
    expect(k.flagged.map((f) => f.severity), ['remove', 'warn']);
    expect(k.flagFor('https://elsewhere.example.org/i.json', key)?.reason, 'Pictures that look like warnings');
    expect(k.flagFor('https://bad.example.org/index.json', 'k')?.reason, 'Gone rogue');
    expect(k.flagFor(url, 'k'), isNull);
  });

  test('withdrawnPacks: one file by hash, or a publisher pack by space, id and up to a version', () {
    final k = parse({
      'withdrawnPacks': [
        {'sha256': sha, 'message': 'A broken file'},
        {'space': '0123456789abcdef', 'id': 'dusk', 'maxVersion': 2, 'message': 'Unreadable at night'},
        {'space': '0123456789abcdef', 'id': 'dawn', 'message': 'Gone'},
        {'sha256': 'short', 'message': 'x'},
        {'space': 'nope', 'id': 'dusk'},
      ],
    });
    expect(k.withdrawn, hasLength(3));
    expect(k.withdrawnWhy(sha: sha, space: 'local', id: 'any', version: 1), 'A broken file');
    expect(k.withdrawnWhy(sha: 'b' * 64, space: '0123456789abcdef', id: 'dusk', version: 2), 'Unreadable at night');
    expect(k.withdrawnWhy(sha: 'b' * 64, space: '0123456789abcdef', id: 'dusk', version: 3), isNull);
    expect(k.withdrawnWhy(sha: 'b' * 64, space: '0123456789abcdef', id: 'dawn', version: 99), 'Gone');
    expect(k.withdrawnWhy(sha: 'b' * 64, space: 'fedcba9876543210', id: 'dawn', version: 1), isNull);
  });

  group('the catalogue in use', () {
    String fx(String name) => File('test/fixtures/catalog/$name').readAsStringSync();
    final catalogKey = fx('test_key.pub.b64').trim();
    tearDown(CompanionCatalog.resetForTest);

    test('the bundled one has none yet', () {
      expect(CompanionCatalog.themeKeys.recommended, isEmpty);
    });

    test('a fetched one brings its keys, and a kept one keeps them', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Prefs(await SharedPreferences.getInstance());
      final client = MockClient((r) async => http.Response(fx(r.url.toString().endsWith('.sig') ? 'themes.json.sig' : 'themes.json'), 200));
      expect(await CompanionCatalog.refresh(prefs, client, publicKey: catalogKey), isNotNull);
      expect(CompanionCatalog.themeKeys.recommended.single.name, 'Dusk Themes');
      expect(CompanionCatalog.themeKeys.flagFor('https://bad.example.org/index.json', 'x')?.severity, 'remove');
      expect(CompanionCatalog.themeKeys.withdrawnWhy(sha: sha, space: '0123456789abcdef', id: 'dusk', version: 1), 'Unreadable at night');
      CompanionCatalog.resetForTest();
      expect(CompanionCatalog.themeKeys.recommended, isEmpty);
      await CompanionCatalog.load(prefs, publicKey: catalogKey);
      expect(CompanionCatalog.themeKeys.recommended, hasLength(1));
      expect(kCatalogUrl, isNotEmpty);
    });
  });

  test('a withdrawn pack is never offered to send, by its hash or by its id', () async {
    final minimal = File('test/fixtures/theme_packs/minimal.odtheme').readAsBytesSync();
    final base = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
    CompanionCatalog.useBundledForTest(jsonEncode({...base, 'withdrawnPacks': [{'sha256': sha256Hex(minimal), 'message': 'Broken'}]}));
    expect((await checkPackFile(minimal, space: 'local')).refusals, ['Withdrawn by OpenDash: Broken']);
    CompanionCatalog.useBundledForTest(jsonEncode({...base, 'withdrawnPacks': [{'space': 'local', 'id': 'dusk', 'message': 'Gone'}]}));
    expect((await checkPackFile(minimal, space: 'local')).refusals, ['Withdrawn by OpenDash: Gone']);
    expect((await checkPackFile(minimal, space: '0123456789abcdef')).refusals, isEmpty);
    CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync());
  });
}
