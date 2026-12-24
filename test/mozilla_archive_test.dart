import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_bundled.g.dart';
import 'package:opendash_companion/scooter/mozilla_archive.dart';
import 'package:opendash_companion/scooter/projection_setup.dart';

const _listingUrl = 'https://archive.mozilla.org/pub/focus/releases/';

// As the archive lists it: betas, `latest`, a version twice, not in order.
const _listing = '''
<a href="/pub/focus/">..</a>
<a href="/pub/focus/releases/161.0/">161.0/</a>
<a href="/pub/focus/releases/162.0/">162.0/</a>
<a href="/pub/focus/releases/162.0.2/">162.0.2/</a>
<a href="/pub/focus/releases/162.0.10/">162.0.10/</a>
<a href="/pub/focus/releases/162.0.10/">162.0.10/</a>
<a href="/pub/focus/releases/163.0b7/">163.0b7/</a>
<a href="/pub/focus/releases/latest/">latest/</a>
<a href="/pub/klar/releases/170.0/">170.0/</a>
''';

String _apk(String v, String abi) => '$_listingUrl$v/android/focus-$v-android-$abi/focus-$v.multi.android-$abi.apk';

void main() {
  setUp(() => CompanionCatalog.useBundledForTest(kBundledCatalogJson));
  tearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));

  ProjectionApp focus([Map<String, Object?> change = const {}]) =>
      installableApp({...CompanionCatalog.entries['org.mozilla.focus']!, ...change})!;

  group('reading the archive', () {
    test('only an archive releases page names a product', () {
      expect(archiveProduct('https://archive.mozilla.org/pub/focus/releases'), 'focus');
      expect(archiveProduct('https://archive.mozilla.org/pub/focus/releases/'), 'focus');
      expect(archiveProduct('https://archive.mozilla.org/pub/focus/'), isNull);
      expect(archiveProduct('http://archive.mozilla.org/pub/focus/releases'), isNull);
      expect(archiveProduct('https://archive.mozilla.org.evil.example/pub/focus/releases'), isNull);
      expect(archiveProduct('https://github.com/x/y/releases'), isNull);
    });

    test('versions: full releases of this product only, newest first by number', () {
      expect(archiveVersions(_listing, 'focus'), ['162.0.10', '162.0.2', '162.0', '161.0']);
      expect(archiveVersions('', 'focus'), isEmpty);
      expect(archiveVersions('<html>Not Found</html>', 'focus'), isEmpty);
    });

    test('the APK for a chip, and its address', () {
      expect(archiveAsset('focus', '162.0.2', ''), 'focus-162.0.2.multi.android-arm64-v8a.apk');
      expect(archiveAsset('focus', '162.0.2', r'focus-.*\.multi\.android-armeabi-v7a\.apk'), 'focus-162.0.2.multi.android-armeabi-v7a.apk');
      expect(archiveAsset('focus', '162.0.2', r'focus-.*\.multi\.android-arm64-v8a\.apk'), 'focus-162.0.2.multi.android-arm64-v8a.apk');
      expect(archiveAsset('focus', '162.0.2', r'arm64'), isNull, reason: 'the whole name must match');
      expect(archiveUrl('focus', '162.0.2', 'focus-162.0.2.multi.android-arm64-v8a.apk'), _apk('162.0.2', 'arm64-v8a'));
    });
  });

  group('findRelease for an app on the archive', () {
    MockClient archive({String listing = _listing, int status = 200, List<String>? asked}) => MockClient((req) async {
      final u = req.url.toString();
      asked?.add('${req.method} $u');
      if (u == _listingUrl) return http.Response(listing, status);
      if (req.method == 'HEAD' && u.endsWith('.apk')) return http.Response('', 200, headers: {'content-length': '111000000'});
      return http.Response('', 404);
    });

    test("the newest version, the head unit's 64-bit build, its size, held to the package and signer", () async {
      final asked = <String>[];
      final app = focus();
      final r = (await findRelease(archive(asked: asked), app, const [], abis: const ['arm64-v8a', 'armeabi-v7a']))!;
      expect(r.version, '162.0.10');
      expect(r.apkUrl, _apk('162.0.10', 'arm64-v8a'));
      expect(r.apkName, 'firefox-focus.apk');
      expect(r.size, 111000000);
      expect(r.sha256, isEmpty);
      expect(r.certSha256, isNull);
      expect(r.apiAssetUrl, isNull);
      expect(asked.first, 'GET $_listingUrl');
      expect(asked.where((a) => a.startsWith('GET https://api.github.com')), isEmpty, reason: 'no GitHub source is asked');
      // Without the chips known, the catalogue's build that runs anywhere.
      expect((await findRelease(archive(), app, const []))!.apkUrl, _apk('162.0.10', 'armeabi-v7a'));
    });

    test('a version the catalogue holds is passed over, and only the newest few are looked through', () async {
      expect((await findRelease(archive(), focus({'skipVersions': ['162.0.10']}), const []))!.version, '162.0.2');
      expect((await findRelease(archive(), focus({'maxVersion': '162.0'}), const []))!.version, '162.0');
      expect(await findRelease(archive(), focus({'maxVersion': '161.0', 'releasesToSearch': 2}), const []), isNull);
    });

    test('nothing to offer when the archive fails or lists nothing', () async {
      expect(await findRelease(archive(status: 503), focus(), const []), isNull);
      expect(await findRelease(archive(listing: '<html></html>'), focus(), const []), isNull);
      expect(await findRelease(MockClient((_) async => throw const SocketException('down')), focus(), const []), isNull);
      expect(await findRelease(archive(), focus({'asset': r'nothing\.apk', 'abiAssets': <String, String>{}}), const []), isNull);
    });

    test('a size the archive does not give is unknown, not a failure', () async {
      final c = MockClient((req) async => req.method == 'HEAD' ? http.Response('', 404) : http.Response(_listing, 200));
      expect((await findRelease(c, focus(), const []))!.size, 0);
    });

    test('the download is refused unless it is Focus signed by Mozilla', () {
      final app = focus();
      ApkInfo info(String pkg, String cert) => ApkInfo(packageName: pkg, versionName: '162.0.10', versionCode: 1, certSha256: [cert]);
      expect(apkProblem(app, fileSha256: 'x', expectedSha256: '', info: info('org.mozilla.focus', app.signer)), isNull);
      expect(apkProblem(app, fileSha256: 'x', expectedSha256: '', info: info('org.mozilla.focus', 'b' * 64)), contains('signed'));
      expect(apkProblem(app, fileSha256: 'x', expectedSha256: '', info: info('org.mozilla.klar', app.signer)), contains("isn't"));
      expect(apkProblem(app, fileSha256: 'x', expectedSha256: '', info: null), contains('not an Android app'));
    });
  });
}
