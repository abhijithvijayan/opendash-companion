import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_bundled.g.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _repo = 'abhijithvijayan/opendash';
const _gh = 'https://api.github.com';
const _mirror = 'https://mirror.example/gh';
const _sources = [_gh, _mirror];

Map<String, Object?> _release(String host) => {
      'assets': [
        {'id': 7, 'name': 'opendash-release.json', 'browser_download_url': '$host/asset/opendash-release.json'},
        {'id': 8, 'name': 'o.apk', 'browser_download_url': '$host/asset/o.apk'},
      ],
    };

/// Each source answers [status] for the release (0: no answer); a 200 names
/// assets under the source's own host.
MockClient _client(Map<String, int> status, {List<String>? seen}) => MockClient((req) async {
      final u = req.url.toString();
      seen?.add(u);
      for (final MapEntry(key: base, value: s) in status.entries) {
        if (u.startsWith('$base/repos/')) {
          if (s == 0) throw const SocketException('no route');
          return http.Response(s == 200 ? jsonEncode(_release(base)) : '', s);
        }
        if (u == '$base/asset/opendash-release.json') {
          return http.Response(jsonEncode({'version': '0.2.1', 'build': 2041, 'apk': 'o.apk', 'sha256': 'ab' * 32}), 200);
        }
      }
      return http.Response('', 404);
    });

Future<ReleaseCheck> _check(MockClient c, {String? lastGood, List<String> sources = _sources, void Function(int)? answered}) =>
    fetchLatest(c, repo: _repo, jsonAsset: 'opendash-release.json', sources: sources, lastGood: lastGood, answered: answered);

void main() {
  test('the built-in list is GitHub, then the mirror', () {
    expect(kBuiltInSources, [_gh, kMirrorBase]);
    expect(kMirrorBase, 'https://opendash-releases.abhijithvijayan.workers.dev/gh');
  });

  test('the last source that answered goes first, the rest in list order', () {
    expect(sourceOrder(['a', 'b', 'c'], 'b'), ['b', 'a', 'c']);
    expect(sourceOrder(['a', 'b', 'c'], null), ['a', 'b', 'c']);
    expect(sourceOrder(['a', 'b'], 'gone'), ['a', 'b'], reason: 'one no longer listed is forgotten');
  });

  for (final status in [0, 403, 404, 429, 500, 502, 503]) {
    test('GitHub answering $status fails over to the mirror, whose asset URLs are used', () async {
      final seen = <String>[];
      int? answeredBy;
      final r = await _check(_client({_gh: status, _mirror: 200}, seen: seen), answered: (i) => answeredBy = i);
      final rel = (r as ReleaseFound).release;
      expect(rel.apkUrl, '$_mirror/asset/o.apk');
      expect(rel.apiAssetUrl, isNull, reason: 'the mirror has no asset API');
      expect(seen.take(2), ['$_gh/repos/$_repo/releases/latest', '$_mirror/repos/$_repo/releases/latest']);
      expect(answeredBy, 1);
    });
  }

  test('GitHub answering stops the check there', () async {
    final seen = <String>[];
    int? answeredBy;
    final rel = ((await _check(_client({_gh: 200, _mirror: 200}, seen: seen), answered: (i) => answeredBy = i)) as ReleaseFound).release;
    expect(seen.where((u) => u.startsWith(_mirror)), isEmpty);
    expect(rel.apiAssetUrl, '$_gh/repos/$_repo/releases/assets/8');
    expect(answeredBy, 0);
  });

  test('the last good source is asked first', () async {
    final seen = <String>[];
    await _check(_client({_gh: 200, _mirror: 200}, seen: seen), lastGood: _mirror);
    expect(seen.first, startsWith(_mirror));
    expect(seen.where((u) => u.startsWith(_gh)), isEmpty);
  });

  test('every source answering 404 is a missing release', () async {
    expect(await _check(_client({_gh: 404, _mirror: 404})), isA<ReleaseMissing>());
    expect(await _check(_client({_gh: 404, _mirror: 0})), isA<ReleaseMissing>(), reason: 'only the sources that answered count');
  });

  test('no source answering, or one refusing, is an unanswered check', () async {
    expect(await _check(_client({_gh: 0, _mirror: 0})), isA<CheckFailed>());
    expect(await _check(_client({_gh: 403, _mirror: 404})), isA<CheckFailed>());
  });

  test('a source whose release file cannot be fetched fails over too', () async {
    final c = MockClient((req) async {
      final u = req.url.toString();
      if (u.startsWith('$_gh/repos/')) return http.Response(jsonEncode(_release('https://blocked')), 200);
      if (u.startsWith('https://blocked/')) throw const SocketException('blocked');
      if (u.startsWith('$_mirror/repos/')) return http.Response(jsonEncode(_release(_mirror)), 200);
      if (u == '$_mirror/asset/opendash-release.json') {
        return http.Response(jsonEncode({'version': '0.2.1', 'build': 2041, 'apk': 'o.apk', 'sha256': 'ab' * 32}), 200);
      }
      return http.Response('', 404);
    });
    expect(((await _check(c)) as ReleaseFound).release.apkUrl, '$_mirror/asset/o.apk');
  });

  test('the beta list is asked of each source the same way', () async {
    final seen = <String>[];
    final c = MockClient((req) async {
      final u = req.url.toString();
      seen.add(u);
      if (u.startsWith('$_gh/')) return http.Response('', 429);
      if (u == '$_mirror/repos/$_repo/releases?per_page=$kBetaListSize') return http.Response(jsonEncode([_release(_mirror)]), 200);
      if (u == '$_mirror/asset/opendash-release.json') {
        return http.Response(jsonEncode({'version': '0.2.1', 'build': 2041, 'apk': 'o.apk', 'sha256': 'ab' * 32}), 200);
      }
      return http.Response('', 404);
    });
    final r = await fetchLatest(c, repo: _repo, jsonAsset: 'opendash-release.json', beta: true, sources: _sources);
    expect((r as ReleaseFound).release.build, 2041);
  });

  group('the catalogue', () {
    test('updateSources replaces the list when every entry is https', () {
      expect(readUpdateSources(['https://a.example/gh', 'https://api.github.com']), ['https://a.example/gh', 'https://api.github.com']);
      expect(readUpdateSources(null), isNull);
      expect(readUpdateSources([]), isNull);
      expect(readUpdateSources(['https://a.example', 'http://b.example']), isNull);
      expect(readUpdateSources(['https://a.example', 3]), isNull);
      expect(readUpdateSources('https://a.example'), isNull);
    });

    test('parseCatalog reads it, and a file without it keeps the built-in list', () {
      const base = '{"schema":1,"issued":5,"apps":[]';
      expect(parseCatalog('$base,"updateSources":["https://m.example/gh"]}')!.updateSources, ['https://m.example/gh']);
      expect(parseCatalog('$base,"updateSources":["ftp://x"]}')!.updateSources, isNull);
      expect(parseCatalog('$base}')!.updateSources, isNull);
    });
  });

  group('checkRelease', () {
    setUp(CompanionCatalog.resetForTest);

    Future<Prefs> prefs() async {
      SharedPreferences.setMockInitialValues({});
      return Prefs(await SharedPreferences.getInstance());
    }

    test('remembers the source that answered and starts there next time', () async {
      final p = await prefs();
      final lines = <String>[];
      await checkRelease(p, _client({_gh: 503, kMirrorBase: 200}), repo: _repo, jsonAsset: 'opendash-release.json', log: lines.add);
      expect(p.lastUpdateSource(kBuiltInSources), kMirrorBase);
      expect(lines.single, 'release check: answered by source 1 (built-in)');
      expect(lines.single, isNot(contains('http')), reason: 'never the URL');
      final seen = <String>[];
      await checkRelease(p, _client({_gh: 200, kMirrorBase: 200}, seen: seen), repo: _repo, jsonAsset: 'opendash-release.json');
      expect(seen.first, startsWith(kMirrorBase));
    });

    test("the catalogue's list replaces the built-in one, and the log says so", () async {
      CompanionCatalog.useBundledForTest('{"schema":1,"issued":5,"apps":[],"updateSources":["$_mirror"]}');
      addTearDown(() => CompanionCatalog.useBundledForTest(kBundledCatalogJson));
      final p = await prefs();
      final seen = <String>[];
      final lines = <String>[];
      await checkRelease(p, _client({_gh: 200, _mirror: 200}, seen: seen), repo: _repo, jsonAsset: 'opendash-release.json', log: lines.add);
      expect(seen.where((u) => u.startsWith(_gh)), isEmpty);
      expect(lines.single, 'release check: answered by source 0 (catalogue)');
    });

    test('a changed list forgets the last source', () async {
      final p = await prefs();
      await p.setLastUpdateSource(kBuiltInSources, kMirrorBase);
      expect(p.lastUpdateSource([_gh, 'https://other.example']), isNull);
      expect(p.lastUpdateSource([kMirrorBase, _gh]), isNull, reason: 'reordered is changed');
    });
  });
}
