import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _repo = 'abhijithvijayan/opendash';
const _gh = 'https://api.github.com';
const _mirror = 'https://mirror.example/gh';
const _sources = [UpdateSource(_gh), UpdateSource(_mirror)];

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

Future<ReleaseCheck> _check(MockClient c, {UpdateSource? lastGood, List<UpdateSource> sources = _sources, void Function(int)? answered}) =>
    fetchLatest(c, repo: _repo, jsonAsset: 'opendash-release.json', sources: sources, lastGood: lastGood, answered: answered);

void main() {
  test('the built-in list is GitHub, then the mirror', () {
    expect(kBuiltInSources, [const UpdateSource(_gh), const UpdateSource(kMirrorBase)]);
    expect(kMirrorBase, 'https://opendash-releases.abhijithvijayan.workers.dev/gh');
  });

  test('a build may carry a pinned IP source, third', () {
    final pin = 'cd' * 32;
    expect(builtInSources('{"url":"https://198.51.100.7/gh","certSha256":"$pin"}'), [
      const UpdateSource(_gh),
      const UpdateSource(kMirrorBase),
      UpdateSource('https://198.51.100.7/gh', certSha256: pin),
    ]);
    expect(builtInSources(''), hasLength(2), reason: 'absent by default');
    for (final bad in ['{', '"https://198.51.100.7/gh"', '{"url":"https://198.51.100.7/gh"}', '{"url":"http://198.51.100.7/gh","certSha256":"$pin"}']) {
      expect(builtInSources(bad), hasLength(2), reason: bad);
    }
  });

  test('a build may carry several pinned IP mirrors as a JSON array; unpinned ones are dropped', () {
    final a = 'aa' * 32, b = 'bb' * 32;
    expect(
      builtInSources('[{"url":"https://198.51.100.7/gh","certSha256":"$a"},'
          '{"url":"https://203.0.113.9/gh","certSha256":"$b"}]'),
      [
        const UpdateSource(_gh),
        const UpdateSource(kMirrorBase),
        UpdateSource('https://198.51.100.7/gh', certSha256: a),
        UpdateSource('https://203.0.113.9/gh', certSha256: b),
      ],
    );
    // a named (unpinned) entry in the array is not trusted as a bare-IP source
    expect(
      builtInSources('[{"url":"https://198.51.100.7/gh","certSha256":"$a"},{"url":"https://example.com/gh"}]'),
      [const UpdateSource(_gh), const UpdateSource(kMirrorBase), UpdateSource('https://198.51.100.7/gh', certSha256: a)],
    );
    expect(builtInSources('[{"url":"https://198.51.100.7/gh"}]'), hasLength(2));
    expect(builtInSources('[]'), hasLength(2));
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
    await _check(_client({_gh: 200, _mirror: 200}, seen: seen), lastGood: const UpdateSource(_mirror));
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
      expect(readUpdateSources(['https://a.example/gh', 'https://api.github.com']),
          [const UpdateSource('https://a.example/gh'), const UpdateSource('https://api.github.com')]);
      expect(readUpdateSources(null), isNull);
      expect(readUpdateSources([]), isNull);
      expect(readUpdateSources(['https://a.example', 'http://b.example']), isNull);
      expect(readUpdateSources(['https://a.example', 3]), isNull);
      expect(readUpdateSources('https://a.example'), isNull);
    });

    test('a source may be pinned to its certificate, an IP literal included', () {
      final pin = 'AB' * 32;
      expect(readUpdateSources([
        {'url': 'https://203.0.113.5/gh', 'certSha256': pin},
        {'url': 'https://[2001:db8::1]/gh', 'certSha256': pin},
        'https://api.github.com',
      ]), [
        UpdateSource('https://203.0.113.5/gh', certSha256: 'ab' * 32),
        UpdateSource('https://[2001:db8::1]/gh', certSha256: 'ab' * 32),
        const UpdateSource('https://api.github.com'),
      ]);
    });

    test('one malformed entry and the whole list is ignored', () {
      final pin = 'ab' * 32;
      for (final bad in [
        {'url': 'http://203.0.113.5/gh', 'certSha256': pin},
        {'url': 'https://203.0.113.5/gh', 'certSha256': 'ab' * 31},
        {'url': 'https://203.0.113.5/gh', 'certSha256': 'zz' * 32},
        {'certSha256': pin},
        {'url': 'https://a.example', 'certSha256': pin, 'extra': 1},
        {'url': 'https://user:pw@a.example'},
      ]) {
        expect(readUpdateSources(['https://api.github.com', bad]), isNull, reason: '$bad');
      }
    });

    test('parseCatalog reads it, and a file without it keeps the built-in list', () {
      const base = '{"schema":1,"issued":5,"apps":[]';
      expect(parseCatalog('$base,"updateSources":["https://m.example/gh"]}')!.updateSources, [const UpdateSource('https://m.example/gh')]);
      expect(parseCatalog('$base,"updateSources":["ftp://x"]}')!.updateSources, isNull);
      expect(parseCatalog('$base}')!.updateSources, isNull);
    });
  });

  group('a pinned source', () {
    final pin = 'ef84b5b21486b9399a34208fff8e8c290bf85b5deb1f11afab3e24865c613f0e';
    late HttpServer server;
    late String url;

    setUp(() async {
      final ctx = SecurityContext()
        ..useCertificateChain('test/fixtures/tls/cert.pem')
        ..usePrivateKey('test/fixtures/tls/key.pem');
      server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, ctx);
      url = 'https://127.0.0.1:${server.port}';
      server.listen((req) {
        final path = req.uri.path;
        if (path == '/gh/repos/$_repo/releases/latest') {
          req.response.write(jsonEncode(_release('$url/gh')));
        } else if (path == '/gh/asset/opendash-release.json') {
          req.response.write(jsonEncode({'version': '0.2.1', 'build': 2041, 'apk': 'o.apk', 'sha256': 'ab' * 32}));
        } else {
          req.response.statusCode = 404;
        }
        req.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('answers through its certificate alone, and its release carries the pin', () async {
      final r = await fetchLatest(_LocalOnly(),
          repo: _repo, jsonAsset: 'opendash-release.json', sources: [UpdateSource('$url/gh', certSha256: pin)]);
      final rel = (r as ReleaseFound).release;
      expect(rel.apkUrl, '$url/gh/asset/o.apk');
      expect(rel.certSha256, pin);
    });

    test('a certificate with another hash is refused, and the next source is asked', () async {
      final c = pinnedClient('00' * 32);
      addTearDown(c.close);
      await expectLater(c.get(Uri.parse('$url/gh/repos/$_repo/releases/latest')), throwsA(isA<HandshakeException>()));
      int? answeredBy;
      final r = await fetchLatest(_client({_mirror: 200}),
          repo: _repo,
          jsonAsset: 'opendash-release.json',
          sources: [UpdateSource('$url/gh', certSha256: '00' * 32), const UpdateSource(_mirror)],
          answered: (i) => answeredBy = i);
      expect((r as ReleaseFound).release.certSha256, isNull);
      expect(answeredBy, 1);
    });

    test('without a pin, the self-signed server is not trusted', () async {
      final r = await fetchLatest(_LocalOnly(),
          repo: _repo, jsonAsset: 'opendash-release.json', sources: [UpdateSource('$url/gh')]);
      expect(r, isNot(isA<ReleaseFound>()));
    });

    test('a pinned release downloads through the pin', () async {
      final dir = await Directory.systemTemp.createTemp('pinned');
      addTearDown(() => dir.delete(recursive: true));
      final r = Release(version: '1', build: 1, sha256: '', apkUrl: '$url/gh/asset/opendash-release.json', apkName: 'x.apk', certSha256: pin);
      final path = await download(_LocalOnly(), r, dir, (_, _) {});
      expect(File(path).readAsStringSync(), contains('2041'));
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
      expect(p.lastUpdateSource([_gh, kMirrorBase]), kMirrorBase);
      expect(lines.single, 'release check: answered by source 1 (built-in)');
      expect(lines.single, isNot(contains('http')), reason: 'never the URL');
      final seen = <String>[];
      await checkRelease(p, _client({_gh: 200, kMirrorBase: 200}, seen: seen), repo: _repo, jsonAsset: 'opendash-release.json');
      expect(seen.first, startsWith(kMirrorBase));
    });

    test("the catalogue's list replaces the built-in one, and the log says so", () async {
      CompanionCatalog.useBundledForTest('{"schema":1,"issued":5,"apps":[],"updateSources":["$_mirror"]}');
      addTearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));
      final p = await prefs();
      final seen = <String>[];
      final lines = <String>[];
      await checkRelease(p, _client({_gh: 200, _mirror: 200}, seen: seen), repo: _repo, jsonAsset: 'opendash-release.json', log: lines.add);
      expect(seen.where((u) => u.startsWith(_gh)), isEmpty);
      expect(lines.single, 'release check: answered by source 0 (catalogue)');
    });

    test('a changed list forgets the last source', () async {
      final p = await prefs();
      await p.setLastUpdateSource([_gh, kMirrorBase], kMirrorBase);
      expect(p.lastUpdateSource([_gh, 'https://other.example']), isNull);
      expect(p.lastUpdateSource([kMirrorBase, _gh]), isNull, reason: 'reordered is changed');
    });
  });

  // The page of a release found on a mirror is GitHub's, which may be gone.
  test('by hand: a release from a mirror leads to its file there, one from GitHub to its page', () {
    Release r(String apk) => Release(version: '0.6.0', build: 60000, apkUrl: apk, apkName: 'opendash-0.6.0.apk', sha256: 'a' * 64, url: 'https://github.com/abhijithvijayan/opendash/releases/tag/v0.6.0');
    final gh = r('https://github.com/abhijithvijayan/opendash/releases/download/v0.6.0/opendash-0.6.0.apk');
    final mirror = r('https://opendash-releases.abhijithvijayan.workers.dev/gh/asset/abhijithvijayan/opendash/v0.6.0/opendash-0.6.0.apk');
    expect(releasePage('abhijithvijayan/opendash', release: gh), gh.url);
    expect(byHandLabel(releasePage('abhijithvijayan/opendash', release: gh)), 'Download from GitHub');
    expect(releasePage('abhijithvijayan/opendash', release: mirror), mirror.apkUrl);
    expect(byHandLabel(releasePage('abhijithvijayan/opendash', release: mirror)), 'Download it yourself');
  });
}

/// The real network, for this machine's own server only: nothing reaches
/// the internet from a test.
class _LocalOnly extends http.BaseClient {
  final _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.host != '127.0.0.1') throw const SocketException('not in tests');
    return _inner.send(request);
  }
}
