import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_bundled.g.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/projection_setup.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/state/official_build.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/projection.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

const _signer = '25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee';
final _catalogue = [for (final e in (jsonDecode(kBundledCatalogJson) as Map)['apps'] as List) (e as Map).cast<String, Object?>()];

Release _release(String id, {String sha = ''}) =>
    Release(version: '1.0.0', build: 0, sha256: sha, apkUrl: 'https://dl/$id.apk', apkName: '$id.apk');

Map<String, Object?> _gh(String tag, List<Map<String, Object?>> assets, {bool prerelease = false, bool draft = false}) =>
    {'tag_name': tag, 'prerelease': prerelease, 'draft': draft, 'html_url': 'https://github.com/x/y/releases/tag/$tag', 'assets': assets};

Map<String, Object?> _asset(String name, {String? digest, int id = 7}) =>
    {'name': name, 'browser_download_url': 'https://github.com/dl/$name', 'id': id, 'digest': ?digest};

void main() {
  final apps = projectionApps(_catalogue);
  final auto = apps.firstWhere((a) => a.id == kOpenAutoId);
  final play = apps.firstWhere((a) => a.id == kOpenPlayId);

  group('the catalogue', () {
    test('offers OpenAuto then OpenPlay, held to OpenDash\'s key and their assets', () {
      expect([for (final a in apps) a.id], [kOpenAutoId, kOpenPlayId]);
      expect(auto.package, 'in.abhijithvijayan.opendash.auto');
      expect(auto.name, 'OpenAuto');
      expect(auto.repo, 'abhijithvijayan/opendash-auto');
      expect(auto.signer, _signer);
      expect(play.package, 'in.abhijithvijayan.opendash.play');
      expect(play.previews, isTrue);
      expect(play.forIphone, isTrue);
    });

    test('one without the entries, or with them hidden, offers nothing', () {
      expect(projectionApps([for (final e in _catalogue) if (e['id'] != kOpenAutoId && e['id'] != kOpenPlayId) e]), isEmpty);
      expect(projectionApps([for (final e in _catalogue) e['id'] == kOpenAutoId ? {...e, 'hidden': true} : e]).map((a) => a.id), [kOpenPlayId]);
      expect(projectionApps([for (final e in _catalogue) e['id'] == kOpenAutoId ? {...e, 'signer': 'nope'} : e]).map((a) => a.id), [kOpenPlayId]);
    });

    test('finds the old copies each replaces: its own replaced entry and S1 Mods\' renamed ones', () {
      final old = oldCopies(_catalogue, {'com.andrerinas.headunitrevived', 'com.asjohn720.openplay', 'com.example.other'});
      expect([for (final o in old) (o.package, o.name, o.forApp)], [
        ('com.andrerinas.headunitrevived', 'Headunit Revived', kOpenAutoId),
        ('com.asjohn720.openplay', "S1 Mods' CarPlay", kOpenPlayId),
      ]);
    });
  });

  group('whether the step is shown', () {
    final found = {kOpenAutoId: _release(kOpenAutoId), kOpenPlayId: _release(kOpenPlayId)};

    test('shown with both when both have a release and neither is on the scooter', () {
      final offer = decideOffer(asked: false, apps: apps, found: found, installed: const {})!;
      expect(offer.choices, ProjectionChoice.values);
      expect(offer.preselected, ProjectionChoice.android);
      expect(offer.chosen(ProjectionChoice.both).map((a) => a.app.id), [kOpenAutoId, kOpenPlayId]);
      expect(offer.chosen(ProjectionChoice.iphone).map((a) => a.app.id), [kOpenPlayId]);
      expect(offer.chosen(ProjectionChoice.notNow), isEmpty);
    });

    test('hidden once answered (Not now is remembered)', () {
      expect(decideOffer(asked: true, apps: apps, found: found, installed: const {}), isNull);
    });

    test('hidden when no release was read, or the catalogue has neither app', () {
      expect(decideOffer(asked: false, apps: apps, found: const {}, installed: const {}), isNull);
      expect(decideOffer(asked: false, apps: const [], found: found, installed: const {}), isNull);
    });

    test('hidden when both are already there; one there leaves the other, without Both', () {
      final both = {auto.package: SignerCheck.genuine, play.package: SignerCheck.genuine};
      expect(decideOffer(asked: false, apps: apps, found: found, installed: both), isNull);
      final one = decideOffer(asked: false, apps: apps, found: found, installed: {auto.package: SignerCheck.genuine})!;
      expect(one.choices, [ProjectionChoice.iphone, ProjectionChoice.notNow]);
      expect(one.preselected, ProjectionChoice.iphone);
    });

    test('a copy signed by someone else does not count as installed', () {
      final offer = decideOffer(asked: false, apps: apps, found: found, installed: {auto.package: SignerCheck.mismatch})!;
      expect(offer.android, isNotNull);
    });

    test('the replacement offered is only the chosen app\'s', () {
      final old = oldCopies(_catalogue, {'com.andrerinas.headunitrevived', 'com.shihab.diplay', 'com.asjohn720.androidauto'});
      final offer = decideOffer(asked: false, apps: apps, found: found, installed: const {}, old: old)!;
      expect(offer.replacedBy(ProjectionChoice.android).map((o) => o.package), ['com.andrerinas.headunitrevived', 'com.asjohn720.androidauto']);
      expect(offer.replacedBy(ProjectionChoice.iphone).map((o) => o.package), ['com.shihab.diplay']);
      expect(offer.replacedBy(ProjectionChoice.both), hasLength(3));
      expect(offer.replacedBy(ProjectionChoice.notNow), isEmpty);
    });

    test('from the catalogue in use and the scooter status', () {
      CompanionCatalog.useBundledForTest(kBundledCatalogJson);
      addTearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));
      final status = ScooterStatus(isOlaHeadUnit: true, otherApps: [
        const OtherApp('com.shihab.diplay', '1.0', isOpenDash: false),
      ]);
      expect(projectionOffer(found: null, status: status, asked: false), isNull);
      final offer = projectionOffer(found: found, status: status, asked: false)!;
      expect(offer.replacedBy(ProjectionChoice.iphone).single.name, 'DiPlay');
      expect(projectionOffer(found: found, status: status, asked: true), isNull);
    });
  });

  group('the release', () {
    test('the newest full release with the named asset, its GitHub digest as the checksum', () {
      final sha = 'a' * 64;
      final r = pickRelease(auto, _gh('v1.2.0', [_asset('notes.txt'), _asset('opendash-auto-1.2.0.apk', digest: 'sha256:$sha')]))!;
      expect(r.version, '1.2.0');
      expect(r.apkUrl, 'https://github.com/dl/opendash-auto-1.2.0.apk');
      expect(r.sha256, sha);
      expect(r.apkName, 'openauto.apk');
      expect(r.apiAssetUrl, 'https://api.github.com/repos/abhijithvijayan/opendash-auto/releases/assets/7');
      expect(pickRelease(auto, _gh('v1.2.0', [_asset('opendash-auto-1.2.0.apk')]))!.sha256, '');
    });

    test('no asset by that name, a draft, or a pre-release (unless the app publishes only those): none', () {
      expect(pickRelease(auto, _gh('v1.2.0', [_asset('other.apk')])), isNull);
      expect(pickRelease(auto, _gh('v1.2.0', [_asset('opendash-auto-1.2.0.apk')], draft: true)), isNull);
      expect(pickRelease(auto, _gh('v1.3.0-beta.1', [_asset('opendash-auto-1.3.0-beta.1.apk')], prerelease: true)), isNull);
      expect(pickRelease(play, _gh('v1.3.0-beta.1', [_asset('opendash-play-1.3.0-beta.1.apk')], prerelease: true)), isNotNull);
    });

    test('asks each source in turn until one has a release', () async {
      final asked = <String>[];
      final client = MockClient((req) async {
        asked.add(req.url.host);
        if (req.url.host == 'api.github.com') return http.Response('busy', 403);
        return http.Response(jsonEncode([_gh('v1.0.0', [_asset('opendash-auto-1.0.0.apk')])]), 200);
      });
      final r = await findRelease(client, auto, const [UpdateSource('https://api.github.com'), UpdateSource('https://mirror.example/gh')]);
      expect(asked, ['api.github.com', 'mirror.example']);
      expect(r!.version, '1.0.0');
      expect(r.apiAssetUrl, isNull);
      final none = await findRelease(MockClient((_) async => http.Response('[]', 200)), auto, const [UpdateSource('https://api.github.com')]);
      expect(none, isNull);
    });
  });


  group('the releases found', () {
    // What each source answers now: the version of each app's newest release.
    late Map<String, String> published;
    late int lookups;
    late Completer<void>? hold;
    late ProviderContainer c;
    var down = false;

    setUp(() async {
      CompanionCatalog.useBundledForTest(kBundledCatalogJson);
      addTearDown(() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync()));
      SharedPreferences.setMockInitialValues({});
      final prefs = Prefs(await SharedPreferences.getInstance());
      published = {kOpenAutoId: '0.1.0', kOpenPlayId: '0.1.0'};
      lookups = 0;
      hold = null;
      down = false;
      final client = MockClient((req) async {
        lookups++;
        await hold?.future;
        if (down) return http.Response('', 503);
        final app = req.url.path.contains(auto.repo) ? auto : play;
        final v = published[app.id]!;
        final name = 'opendash-${app == auto ? 'auto' : 'play'}-$v.apk';
        return http.Response(jsonEncode([_gh('v$v', [_asset(name)])]), 200);
      });
      c = ProviderContainer(overrides: [
        prefsProvider.overrideWithValue(prefs),
        catalogOffersProvider.overrideWithValue(true),
        appLogProvider.overrideWithValue(AppLog(File('${Directory.systemTemp.createTempSync('projection-found').path}/c.log'))),
        httpProvider.overrideWithValue(client),
      ]);
      addTearDown(c.dispose);
    });

    test('each OpenDash install looks again, and its answer replaces the last', () async {
      final found = c.read(projectionReleasesProvider.notifier);
      await found.prepare();
      expect(c.read(projectionReleasesProvider)!.values.map((r) => r.version), everyElement('0.1.0'));
      final first = found.foundAt!;
      published = {kOpenAutoId: '0.2.0', kOpenPlayId: '0.2.0'};
      await found.prepare();
      expect(c.read(projectionReleasesProvider)!.values.map((r) => r.version), everyElement('0.2.0'));
      expect(found.foundAt!.isBefore(first), isFalse);
    });

    test('a lookup that finds nothing at all keeps what the last one found', () async {
      final found = c.read(projectionReleasesProvider.notifier);
      await found.prepare();
      final first = found.foundAt!;
      down = true;
      await found.prepare();
      expect(c.read(projectionReleasesProvider)!.keys, unorderedEquals([kOpenAutoId, kOpenPlayId]));
      expect(c.read(projectionReleasesProvider)!.values.map((r) => r.version), everyElement('0.1.0'));
      expect(found.foundAt, first, reason: 'still as old as when found, so the install asks again');
    });

    test('never two lookups at once', () async {
      final found = c.read(projectionReleasesProvider.notifier);
      hold = Completer<void>();
      final a = found.prepare();
      final b = found.prepare();
      hold!.complete();
      await Future.wait([a, b]);
      expect(lookups, 2); // one request per app, once
    });

    test('the install asks again only when what was found is a few minutes old', () async {
      final found = c.read(projectionReleasesProvider.notifier);
      await found.prepare();
      published = {kOpenAutoId: '0.2.0', kOpenPlayId: '0.2.0'};
      final before = lookups;
      expect(await found.recheck(auto), isNull);
      expect(lookups, before);
      found.foundAt = DateTime.now().subtract(kReleaseFreshFor + const Duration(seconds: 1));
      expect((await found.recheck(auto))!.version, '0.2.0');
      expect(releaseStale(null, DateTime.now()), isTrue);
    });
  });

  group('the install', () {
    final bytes = List.filled(32, 5);
    final sha = sha256.convert(bytes).toString();
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('projection-test'));
    tearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    MockClient files({Set<String> broken = const {}}) => MockClient((req) async {
      final id = req.url.pathSegments.last.replaceAll('.apk', '');
      return broken.contains(id) ? http.Response('gone', 404) : http.Response.bytes(bytes, 200);
    });

    Future<ApkInfo?> inspect(String path) async => ApkInfo(
      packageName: path.endsWith('openplay.apk') ? play.package : auto.package,
      versionName: '1.0.0',
      versionCode: 1,
      certSha256: const [_signer],
    );

    Future<Operation> run(Operation op) async {
      await op.run().drain<void>();
      return op;
    }

    test('both apps installed, and an old copy removed only when ticked', () async {
      final adb = FakeAdb(answers: {'pm uninstall': 'Success'});
      final op = await run(projectionInstallOps(
        adb,
        files(),
        [(app: auto, release: _release(kOpenAutoId, sha: sha)), (app: play, release: _release(kOpenPlayId))],
        dir,
        inspect: inspect,
        remove: const [OldCopy(package: 'com.andrerinas.headunitrevived', name: 'Headunit Revived', forApp: kOpenAutoId)],
      ));
      expect(op.failed, isFalse);
      expect(op.title, 'Installing OpenAuto and OpenPlay');
      expect(op.doneNote, "Installed OpenAuto and OpenPlay. They're in Apps on the scooter.");
      expect(adb.log.where((l) => l.startsWith('install ')), hasLength(2));
      expect(adb.log, contains('pm uninstall com.andrerinas.headunitrevived'));
      expect(adb.log.where((l) => l.startsWith('pm uninstall')), hasLength(1));
      expect(describeProjectionOutcome(ProjectionChoice.both, op), 'projection setup: both, installed, removed 1 older');
      expect(dir.existsSync(), isFalse);
    });

    test('nothing removed when nothing was ticked', () async {
      final adb = FakeAdb();
      await run(projectionInstallOps(adb, files(), [(app: auto, release: _release(kOpenAutoId))], dir, inspect: inspect));
      expect(adb.log.where((l) => l.startsWith('pm uninstall')), isEmpty);
    });

    test('the first failing warns and lets the second go on; its old copy is kept', () async {
      final adb = FakeAdb(answers: {'pm uninstall': 'Success'});
      final op = await run(projectionInstallOps(
        adb,
        files(broken: {kOpenAutoId}),
        [(app: auto, release: _release(kOpenAutoId)), (app: play, release: _release(kOpenPlayId))],
        dir,
        inspect: inspect,
        remove: const [OldCopy(package: 'com.andrerinas.headunitrevived', name: 'Headunit Revived', forApp: kOpenAutoId)],
      ));
      expect(op.failed, isFalse);
      expect(op.steps.first.state, StepState.warning);
      expect(op.steps.first.detail, endsWith(kAddLater));
      expect(adb.log.where((l) => l.startsWith('install ')).single, contains('openplay'));
      expect(adb.log.where((l) => l.startsWith('pm uninstall')), isEmpty);
      expect(describeProjectionOutcome(ProjectionChoice.both, op), startsWith('projection setup: both, partly installed'));
    });

    test('the only one failing fails plainly, saying it can be added later', () async {
      final adb = FakeAdb(installError: const InstallFailure('Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]'));
      final op = await run(projectionInstallOps(adb, files(), [(app: play, release: _release(kOpenPlayId))], dir, inspect: inspect));
      expect(op.failed, isTrue);
      final failed = op.steps.firstWhere((s) => s.state == StepState.failed);
      expect(failed.id, 'install-openplay');
      expect(failed.detail, endsWith(kAddLater));
      expect(describeProjectionOutcome(ProjectionChoice.iphone, op), 'projection setup: iphone, failed at install-openplay');
    });

    test('a download that is not the app, or not its developer\'s, is refused', () async {
      Future<ApkInfo?> wrongKey(String path) async =>
          ApkInfo(packageName: auto.package, versionName: '1', versionCode: 1, certSha256: const ['00']);
      final adb = FakeAdb();
      final op = await run(projectionInstallOps(adb, files(), [(app: auto, release: _release(kOpenAutoId))], dir, inspect: wrongKey));
      expect(op.failed, isTrue);
      expect(op.steps.first.detail, startsWith("The download isn't signed by OpenAuto's developer."));
      expect(adb.log.where((l) => l.startsWith('install ')), isEmpty);
      expect(apkProblem(auto, fileSha256: 'b' * 64, expectedSha256: 'a' * 64, info: null), "The download doesn't match the release's checksum.");
    });

    test('a newer release found right before the download is the one installed', () async {
      final fetched = <String>[];
      final client = MockClient((req) async {
        fetched.add(req.url.toString());
        return http.Response.bytes(bytes, 200);
      });
      final newer = Release(version: '0.2.0', build: 0, sha256: '', apkUrl: 'https://dl/new/openauto.apk', apkName: 'openauto.apk');
      final op = await run(projectionInstallOps(FakeAdb(), client, [(app: auto, release: _release(kOpenAutoId)), (app: play, release: _release(kOpenPlayId))], dir,
          inspect: inspect, recheck: (app) async => app == auto ? newer : null));
      expect(op.failed, isFalse);
      // OpenPlay's answer was none: the one found is kept.
      expect(fetched, ['https://dl/new/openauto.apk', 'https://dl/openplay.apk']);
      expect(op.steps.first.cause, 'newer: 0.2.0');
    });

    test('the link is brought back before each install, after OpenDash restarted', () async {
      final adb = FakeAdb();
      final order = <String>[];
      final op = await run(projectionInstallOps(adb, files(), [(app: auto, release: _release(kOpenAutoId)), (app: play, release: _release(kOpenPlayId))], dir,
          inspect: inspect, relink: () async {
        order.add('relink ${adb.log.where((l) => l.startsWith('install ')).length}');
        return null;
      }));
      expect(op.failed, isFalse);
      expect(order, ['relink 0', 'relink 1']);
      expect(adb.log.where((l) => l.startsWith('install ')), hasLength(2));
    });

    test('a link that stays dead fails the install as before, with why', () async {
      final adb = FakeAdb(installError: const AdbFailure('Not connected to the scooter.', linkWasUp: false));
      final op = await run(projectionInstallOps(adb, files(), [(app: play, release: _release(kOpenPlayId))], dir,
          inspect: inspect, relink: () async => 'reconnect: no answer in 20 s'));
      expect(op.failed, isTrue);
      final failed = op.steps.firstWhere((s) => s.state == StepState.failed);
      expect(failed.detail, 'Not connected to the scooter. $kAddLater');
      expect(failed.cause, 'reconnect: no answer in 20 s');
    });

    test('never removes the scooter\'s own software or OpenDash', () {
      expect(
        () => projectionInstallOps(FakeAdb(), files(), [(app: auto, release: _release(kOpenAutoId))], dir,
            inspect: inspect, remove: const [OldCopy(package: 'in.abhijithvijayan.opendash', name: 'x', forApp: kOpenAutoId)]),
        throwsArgumentError,
      );
    });
  });
}
