import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/releases/release.dart';

const _repo = 'abhijithvijayan/opendash';
const _base = 'https://github.com/$_repo/releases';
const _manifest = 'opendash-release.json';
final _checksum = 'a1' * 32;
const _latest = 'https://api.github.com/repos/abhijithvijayan/opendash/releases/latest';

/// GitHub alone, for what happens once every source has failed.
const _githubOnly = [UpdateSource('https://api.github.com')];

Map<String, Object?> _github({bool withJson = true, bool withApk = true}) => {
      'tag_name': 'v0.2.1',
      'html_url': 'https://github.com/abhijithvijayan/opendash/releases/tag/v0.2.1',
      'published_at': '2026-11-24T10:00:00Z',
      'body': 'Faster gauges.\n\n- Fixes the clock.',
      'assets': [
        if (withJson) {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/opendash-release.json'},
        if (withApk) {'id': 42, 'name': 'opendash-0.2.1.apk', 'browser_download_url': 'https://dl/opendash-0.2.1.apk'},
      ],
    };

const _json = {'version': '0.2.1', 'build': 2041, 'apk': 'opendash-0.2.1.apk', 'sha256': 'ABCDEF0123', 'git_sha': 'x', 'min_build': 0};

MockClient _client({Map<String, Object?>? github, int status = 200, List<http.Request>? seen}) => MockClient((req) async {
      seen?.add(req);
      if (req.url.toString() == _latest) return http.Response(jsonEncode(github ?? _github()), status);
      if (req.url.toString() == 'https://dl/opendash-release.json') return http.Response(jsonEncode(_json), 200);
      return http.Response('nope', 404);
    });

void main() {
  test('finds the release from its json asset', () async {
    final seen = <http.Request>[];
    final r = await fetchLatest(_client(seen: seen), repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json');
    final rel = (r as ReleaseFound).release;
    expect(rel.version, '0.2.1');
    expect(rel.build, 2041);
    expect(rel.sha256, 'abcdef0123');
    expect(rel.apkUrl, 'https://dl/opendash-0.2.1.apk');
    expect(rel.apkName, 'opendash-0.2.1.apk');
    expect(rel.notes, 'Faster gauges.\n\n- Fixes the clock.');
    expect(rel.published, '2026-11-24');
    expect(seen.first.headers['User-Agent'], 'OpenDashCompanion');
    expect(seen.first.url.query, isEmpty);
  });

  test('min_build is read from the json, 0 when absent', () async {
    final client = MockClient((req) async {
      if (req.url.toString() == _latest) return http.Response(jsonEncode(_github()), 200);
      return http.Response(jsonEncode({..._json, 'min_build': 2030}), 200);
    });
    final r = ((await fetchLatest(client, repo: _repo, jsonAsset: _manifest)) as ReleaseFound).release;
    expect(r.minBuild, 2030);
    final plain = ((await fetchLatest(_client(), repo: _repo, jsonAsset: _manifest)) as ReleaseFound).release;
    expect(plain.minBuild, 0);
  });

  group('updateRequired', () {
    final r = Release(version: '0.4.0', build: 200, sha256: '', apkUrl: '', apkName: '', minBuild: 150);
    test('older than min_build → required', () => expect(updateRequired(r, installedBuild: 140), isTrue));
    test('at min_build → not required', () => expect(updateRequired(r, installedBuild: 150), isFalse));
    test('a dev build (0) never is', () => expect(updateRequired(r, installedBuild: 0), isFalse));
    test('no min_build → never', () {
      final open = Release(version: '0.4.0', build: 200, sha256: '', apkUrl: '', apkName: '');
      expect(updateRequired(open, installedBuild: 1), isFalse);
    });
  });

  test('missing assets → ReleaseMissing', () async {
    expect(await fetchLatest(_client(github: _github(withJson: false)), repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json'),
        isA<ReleaseMissing>());
    expect(await fetchLatest(_client(github: _github(withApk: false)), repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json'),
        isA<ReleaseMissing>());
  });

  test('no releases (404) → ReleaseMissing', () async {
    expect(await fetchLatest(_client(status: 404), repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json'), isA<ReleaseMissing>());
  });

  test('fetch failure is a CheckFailed, not a throw', () async {
    final offline = MockClient((_) async => throw const SocketException('Failed host lookup'));
    expect(await fetchLatest(offline, repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json'), isA<CheckFailed>());
    expect(await fetchLatest(_client(status: 403), repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json'), isA<CheckFailed>());
  });

  for (final status in [403, 429, 503]) {
    test('HTTP $status automatically falls back to the stable manifest', () async {
      final seen = <String>[];
      final client = MockClient((req) async {
        seen.add(req.url.toString());
        if (seen.last == _latest) return http.Response('', status);
        return http.Response(jsonEncode({..._json, 'sha256': _checksum}), 200);
      });
      final result = await fetchLatest(client, repo: _repo, jsonAsset: _manifest, sources: _githubOnly);
      final r = (result as ReleaseFound).release;
      expect(seen, [_latest, '$_base/latest/download/$_manifest']);
      expect(r.build, 2041);
      expect(r.sha256, _checksum);
      expect(r.apkUrl, '$_base/download/v0.2.1/opendash-0.2.1.apk');
      expect(r.url, '$_base/tag/v0.2.1');
    });
  }

  test('beta fallback takes the highest build from the feed and its tagged manifests', () async {
    const versions = {'0.4.0-beta.1': 39951, '0.3.0': 30000};
    final feed = '<feed xmlns="http://www.w3.org/2005/Atom">'
        '${versions.keys.map((v) => '<entry><link rel="alternate" href="$_base/tag/v$v"/></entry>').join()}'
        '</feed>';
    final client = MockClient((req) async {
      final u = req.url.toString();
      if (req.url.host == 'api.github.com') return http.Response('', 429);
      if (u == '$_base.atom') return http.Response(feed, 200);
      for (final e in versions.entries) {
        if (u == '$_base/download/v${e.key}/$_manifest') {
          return http.Response(jsonEncode({'version': e.key, 'apk': 'o.apk', 'build': e.value, 'sha256': _checksum}), 200);
        }
      }
      fail('Unexpected request: $u');
    });
    final r = ((await fetchLatest(client, repo: _repo, jsonAsset: _manifest, beta: true, sources: _githubOnly)) as ReleaseFound).release;
    expect(r.build, 39951);
    expect(r.prerelease, isTrue);
    expect(r.apkUrl, '$_base/download/v0.4.0-beta.1/o.apk');
  });

  test('a malformed fallback or a manifest with an unsafe filename never produces an install offer', () async {
    for (final body in ['{', jsonEncode({..._json, 'apk': '../file.apk', 'sha256': _checksum})]) {
      final client = MockClient((req) async => req.url.host == 'api.github.com' ? http.Response('', 403) : http.Response(body, 200));
      expect(await fetchLatest(client, repo: _repo, jsonAsset: _manifest, sources: _githubOnly), isA<CheckFailed>());
    }
  });

  test('a failed APK transfer retries the same asset from the API', () async {
    final dir = await Directory.systemTemp.createTemp('asset-retry');
    addTearDown(() => dir.delete(recursive: true));
    final gh = _github();
    final seen = <String>[];
    final client = MockClient((req) async {
      final u = req.url.toString();
      seen.add(u);
      if (u == _latest) return http.Response(jsonEncode(gh), 200);
      if (u == 'https://dl/$_manifest') return http.Response(jsonEncode(_json), 200);
      if (u == 'https://dl/opendash-0.2.1.apk') return http.Response('', 503);
      expect(req.headers['Accept'], 'application/octet-stream');
      return http.Response.bytes([2, 3, 4], 200);
    });
    final r = ((await fetchLatest(client, repo: _repo, jsonAsset: _manifest)) as ReleaseFound).release;
    final path = await download(client, r, dir, (_, _) {});
    expect(seen, [_latest, 'https://dl/$_manifest', r.apkUrl, 'https://api.github.com/repos/$_repo/releases/assets/42']);
    expect(await File(path).readAsBytes(), [2, 3, 4]);
  });

  test('Windows line endings in the notes are normalised', () async {
    final g = _github()..['body'] = 'One.\r\n\r\n- Two.';
    final rel = ((await fetchLatest(_client(github: g), repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json')) as ReleaseFound).release;
    expect(rel.notes, 'One.\n\n- Two.');
  });

  test('notes are capped', () async {
    final g = _github()..['body'] = 'x' * 20000;
    final rel = ((await fetchLatest(_client(github: g), repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json')) as ReleaseFound).release;
    expect(rel.notes.length, 8000);
  });

  group('the beta channel', () {
    const list = 'https://api.github.com/repos/abhijithvijayan/opendash/releases?per_page=5';
    Map<String, Object?> gh(String version, {bool pre = false, bool draft = false}) => {
          'tag_name': 'v$version',
          'html_url': 'https://github.com/abhijithvijayan/opendash/releases/tag/v$version',
          'published_at': '2026-11-30T10:00:00Z',
          'body': 'Notes for $version.',
          'prerelease': pre,
          'draft': draft,
          'assets': [
            {'name': 'opendash-release.json', 'browser_download_url': 'https://dl/$version.json'},
            {'name': 'opendash-$version.apk', 'browser_download_url': 'https://dl/opendash-$version.apk'},
          ],
        };
    MockClient listing(List<Map<String, Object?>> releases, Map<String, int> builds, {int status = 200, List<http.Request>? seen}) =>
        MockClient((req) async {
          seen?.add(req);
          final u = req.url.toString();
          if (u == list) return http.Response(jsonEncode(releases), status);
          if (u == _latest) return http.Response(jsonEncode(releases.firstWhere((r) => r['prerelease'] != true)), 200);
          for (final e in builds.entries) {
            if (u == 'https://dl/${e.key}.json') {
              return http.Response(
                  jsonEncode({'version': e.key, 'build': e.value, 'apk': 'opendash-${e.key}.apk', 'sha256': 'ab12cd'}), 200);
            }
          }
          return http.Response('nope', 404);
        });
    Future<Release> found(MockClient c, {bool beta = true}) async =>
        ((await fetchLatest(c, repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json', beta: beta)) as ReleaseFound).release;

    test('stable asks for the newest full release only', () async {
      final seen = <http.Request>[];
      final c = listing([gh('0.4.0-beta.1', pre: true), gh('0.3.0')], {'0.4.0-beta.1': 30051, '0.3.0': 30000}, seen: seen);
      final r = await found(c, beta: false);
      expect(r.version, '0.3.0');
      expect(r.prerelease, isFalse);
      expect(seen.first.url.toString(), _latest);
    });

    test('beta takes the highest build of the newest releases, pre-release or not', () async {
      final seen = <http.Request>[];
      final c = listing([gh('0.4.0-beta.2', pre: true), gh('0.3.1'), gh('0.4.0-beta.1', pre: true)],
          {'0.4.0-beta.2': 39952, '0.3.1': 30100, '0.4.0-beta.1': 39951},
          seen: seen);
      final r = await found(c);
      expect(r.version, '0.4.0-beta.2');
      expect(r.build, 39952);
      expect(r.prerelease, isTrue);
      expect(r.notes, 'Notes for 0.4.0-beta.2.');
      expect(r.apkUrl, 'https://dl/opendash-0.4.0-beta.2.apk');
      expect(seen.first.url.toString(), list);
      expect(seen.first.url.queryParameters.keys, ['per_page'], reason: 'nothing about the rider');
      expect(seen.first.headers['User-Agent'], 'OpenDashCompanion');
    });

    test('a stable newer than every beta is what a beta rider gets', () async {
      final c = listing([gh('0.4.0'), gh('0.4.0-beta.2', pre: true)], {'0.4.0': 40000, '0.4.0-beta.2': 39952});
      final r = await found(c);
      expect(r.version, '0.4.0');
      expect(r.prerelease, isFalse);
    });

    test('drafts and releases without their files are left out', () async {
      final c = listing([gh('0.5.0', draft: true), gh('0.4.1-beta.1', pre: true), gh('0.4.0')],
          {'0.5.0': 50000, '0.4.0': 40000});
      expect((await found(c)).version, '0.4.0');
    });

    test('nothing usable is ReleaseMissing; a refused list is CheckFailed', () async {
      expect(await fetchLatest(listing([], {}), repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json', beta: true),
          isA<ReleaseMissing>());
      expect(
          await fetchLatest(listing([], {}, status: 403), repo: 'abhijithvijayan/opendash', jsonAsset: 'opendash-release.json', beta: true),
          isA<CheckFailed>());
    });
  });

  group('offerUpdate', () {
    const rel = Release(version: '0.2.1', build: 2041, sha256: 'a', apkUrl: 'u', apkName: 'n');
    test('nothing installed → offered', () => expect(offerUpdate(rel, installedBuild: null), isTrue));
    test('newer → offered', () => expect(offerUpdate(rel, installedBuild: 2040), isTrue));
    test('same → not offered', () => expect(offerUpdate(rel, installedBuild: 2041), isFalse));
    test('skipped → not offered', () => expect(offerUpdate(rel, installedBuild: 2000, skippedBuild: 2041), isFalse));
  });

  test('download writes the file and reports progress', () async {
    final dir = await Directory.systemTemp.createTemp('dl');
    final client = MockClient((req) async => http.Response.bytes(List.filled(1000, 7), 200, headers: {'content-length': '1000'}));
    final progress = <int>[];
    const rel = Release(version: '0.2.1', build: 2041, sha256: 'a', apkUrl: 'https://dl/opendash-0.2.1.apk', apkName: 'opendash-0.2.1.apk');
    final path = await download(client, rel, dir, (sent, total) => progress.add(sent));
    expect(File(path).lengthSync(), 1000);
    expect(path.endsWith('opendash-0.2.1.apk'), isTrue);
    expect(progress.last, 1000);
  });

  test('a download that stops sending times out instead of hanging', () async {
    final dir = await Directory.systemTemp.createTemp('dl');
    final stalled = StreamController<List<int>>();
    final client = MockClient.streaming((req, body) async {
      stalled.add([1, 2, 3]);
      return http.StreamedResponse(stalled.stream, 200, contentLength: 1000);
    });
    const rel = Release(version: '0.2.1', build: 2041, sha256: 'a', apkUrl: 'https://dl/x.apk', apkName: 'x.apk');
    await expectLater(download(client, rel, dir, (_, _) {}, idleTimeout: const Duration(milliseconds: 100)), throwsA(isA<TimeoutException>()));
  });

  // 2026-12-14: a rider was offered beta.6, then beta.7, ... A release whose
  // file could not be read was passed over for the one below it.
  group('a newer release that cannot be read', () {
    Map<String, Object?> gh(String src, int n) => {
          'tag_name': 'v0.6.0-beta.$n',
          'prerelease': true,
          'html_url': '$_base/tag/v0.6.0-beta.$n',
          'published_at': '',
          'body': '',
          'assets': [
            {'name': _manifest, 'browser_download_url': 'https://dl/$src/$n.json'},
            {'id': n, 'name': 'opendash-0.6.0-beta.$n.apk', 'browser_download_url': 'https://dl/$src/$n.apk'},
          ],
        };
    const mirror = 'https://mirror.example/gh';
    MockClient client({required Set<String> unread}) => MockClient((req) async {
          final u = req.url.toString();
          for (final (src, base) in [('gh', 'https://api.github.com'), ('m', mirror)]) {
            if (u == '$base/repos/$_repo/releases?per_page=$kBetaListSize') {
              return http.Response(jsonEncode([for (var n = 22; n > 17; n--) gh(src, n)]), 200);
            }
          }
          final m = RegExp(r'^https://dl/(\w+)/(\d+)\.json$').firstMatch(u);
          if (m == null) return http.Response('nope', 404);
          if (unread.contains('${m[1]}/${m[2]}')) return http.Response('', 503);
          final n = int.parse(m[2]!);
          return http.Response(
              jsonEncode({'version': '0.6.0-beta.$n', 'build': 59950 + n, 'apk': 'opendash-0.6.0-beta.$n.apk', 'sha256': _checksum, 'min_build': 0}),
              200);
        });

    test('is never passed over for an older one', () async {
      final r = await fetchLatest(client(unread: {'gh/22'}), repo: _repo, jsonAsset: _manifest, beta: true, sources: _githubOnly);
      expect(r, isA<CheckFailed>());
      expect((r as CheckFailed).why, 'Version 0.6.0-beta.22 could not be read. Try again soon.');
    });

    test('the next source is asked, and its answer counts', () async {
      final answered = <int>[];
      final r = await fetchLatest(client(unread: {'gh/22'}), repo: _repo, jsonAsset: _manifest, beta: true,
          sources: const [UpdateSource('https://api.github.com'), UpdateSource(mirror)], answered: answered.add);
      expect((r as ReleaseFound).release.version, '0.6.0-beta.22');
      expect(answered, [1]);
    });

    test('an older one that cannot be read changes nothing', () async {
      final r = await fetchLatest(client(unread: {'gh/19'}), repo: _repo, jsonAsset: _manifest, beta: true, sources: _githubOnly);
      expect((r as ReleaseFound).release.version, '0.6.0-beta.22');
    });
  });
}
