import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/discovery/device.dart';
import 'package:opendash_companion/releases/background.dart';
import 'package:opendash_companion/releases/lan_offer.dart';
import 'package:opendash_companion/releases/notify.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

final _apk = List.filled(64, 7);
final _sha = sha256.convert(_apk).toString();
Release _rel({int build = 2050, bool prerelease = false}) =>
    Release(version: '0.2.2', build: build, sha256: _sha, apkUrl: 'https://dl/o.apk', apkName: 'o.apk', notes: 'n', prerelease: prerelease);

OpenDashAccepts _accepts({bool auto = true, int installed = 2041, int skipped = 0, bool? beta}) =>
    OpenDashAccepts(auto: auto, installed: installed, skipped: skipped, beta: beta);

String _acceptsJson({bool auto = true, int installed = 2041, int skipped = 0}) =>
    jsonEncode({'auto': auto, 'installed': installed, 'skipped': skipped});

Future<Prefs> _prefs({List<Recent> recents = const [Recent('10.0.0.5', build: 2041, seen: 2)]}) async {
  SharedPreferences.setMockInitialValues({});
  final p = Prefs(await SharedPreferences.getInstance());
  await p.setRecents(recents);
  return p;
}

Future<HeldBuild> _held(Prefs prefs, Directory dir, {Release? r}) async {
  final rel = r ?? _rel();
  final f = File('${dir.path}/o.apk')..writeAsBytesSync(_apk);
  await prefs.setHeldOpenDash({
    'version': rel.version,
    'build': rel.build,
    'apk': rel.apkName,
    'sha256': rel.sha256,
    'notes': rel.notes,
    'published': '',
    'prerelease': rel.prerelease,
    'path': f.path,
  });
  return heldBuild(prefs)!;
}

ApkInfo _official([String pkg = kOpenDashPackage]) =>
    ApkInfo(packageName: pkg, versionName: '0.2.2', versionCode: 2050, certSha256: [kOpenDashCertSha256]);

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('bg'));
  tearDown(() => dir.delete(recursive: true));

  group('acceptsUnasked', () {
    test('a newer build to an OpenDash that updates by itself', () {
      expect(acceptsUnasked(_rel(), _accepts(), installed: 2041, companionSkipped: 0), isTrue);
    });
    test('not when automatic updates are off, or OpenDash said nothing', () {
      expect(acceptsUnasked(_rel(), _accepts(auto: false), installed: 2041, companionSkipped: 0), isFalse);
      expect(acceptsUnasked(_rel(), null, installed: 2041, companionSkipped: 0), isFalse);
    });
    test('not the same or an older build, nor to a copy that cannot be believed', () {
      expect(acceptsUnasked(_rel(), _accepts(installed: 2050), installed: 2050, companionSkipped: 0), isFalse);
      expect(acceptsUnasked(_rel(), _accepts(installed: 2060), installed: 2060, companionSkipped: 0), isFalse);
      expect(acceptsUnasked(_rel(), _accepts(), installed: null, companionSkipped: 0), isFalse);
    });
    test('not a build skipped on either side, nor one already staged', () {
      expect(acceptsUnasked(_rel(), _accepts(skipped: 2050), installed: 2041, companionSkipped: 0), isFalse);
      expect(acceptsUnasked(_rel(), _accepts(), installed: 2041, companionSkipped: 2050), isFalse);
      expect(acceptsUnasked(_rel(), _accepts(), installed: 2041, companionSkipped: 0, staged: 2050), isFalse);
    });
    test('a pre-release only to an OpenDash on the beta channel', () {
      expect(acceptsUnasked(_rel(prerelease: true), _accepts(), installed: 2041, companionSkipped: 0), isFalse);
      expect(acceptsUnasked(_rel(prerelease: true), _accepts(beta: true), installed: 2041, companionSkipped: 0), isTrue);
    });
  });

  group('shouldFetchInBackground', () {
    bool fetch({bool unmetered = true, int seen = 2041, int skipped = 0, int? held, int build = 2050}) =>
        shouldFetchInBackground(_rel(build: build), unmetered: unmetered, seenBuild: seen, skipped: skipped, heldBuild: held);
    test('a newer build on an unmetered network', () => expect(fetch(), isTrue));
    test('never on a metered one', () => expect(fetch(unmetered: false), isFalse));
    test('not before a scooter with OpenDash has been seen', () => expect(fetch(seen: 0), isFalse));
    test('not what the scooter already has', () => expect(fetch(seen: 2050), isFalse));
    test('not a build skipped here', () => expect(fetch(skipped: 2050), isFalse));
    test('only one newer than the build kept', () {
      expect(fetch(held: 2050), isFalse);
      expect(fetch(held: 2060), isFalse);
      expect(fetch(held: 2045), isTrue);
    });
  });

  group('fetchInBackground', () {
    MockClient apk(List<int> bytes) => MockClient((_) async => http.Response.bytes(bytes, 200));

    test('keeps a verified build as the only one', () async {
      final prefs = await _prefs();
      File('${dir.path}/older.apk').writeAsBytesSync([1]);
      final got = await fetchInBackground(prefs, apk(_apk), _rel(), dir, (_) async => _official());
      expect(got!.release.build, 2050);
      expect(heldBuild(prefs)!.apk.readAsBytesSync(), _apk);
      expect(dir.listSync().map((f) => f.uri.pathSegments.last), ['o.apk']);
    });

    test('a download that fails a check is not kept, and the build kept before stays', () async {
      final prefs = await _prefs();
      await _held(prefs, dir, r: _rel(build: 2045));
      final kept = Directory('${dir.path}/k')..createSync();
      expect(await fetchInBackground(prefs, apk([9, 9]), _rel(), kept, (_) async => _official()), isNull, reason: 'checksum');
      expect(await fetchInBackground(prefs, apk(_apk), _rel(), kept, (_) async => _official('other.app')), isNull, reason: 'package');
      expect(heldBuild(prefs)!.release.build, 2045);
    });
  });

  group('sendInBackground', () {
    Stream<DiscoveredDevice> none() => const Stream.empty();

    FakeAdb scooter({String? accepts, String? staged}) => FakeAdb(answers: {
          'cat $kOpenDashInbox/accepts.json': accepts ?? _acceptsJson(),
          'cat $kOpenDashInbox/incoming/opendash-release.json': ?staged,
        });

    test('stages the build exactly as the foreground does, then says so', () async {
      final prefs = await _prefs();
      final held = await _held(prefs, dir);
      final adb = scooter()..known['10.0.0.5'] = ConnectOutcome.ok;
      final notes = <String>[];
      final out = await sendInBackground(prefs, adb, held, Directory('${dir.path}/send'),
          discover: none, notify: (t, b) async => notes.addAll([t, b]));
      expect(out, 'sent 2050');
      const inbox = '$kOpenDashInbox/incoming';
      final pushes = adb.log.where((l) => l.startsWith('push ')).map((l) => l.split(' ').last).toList();
      expect(pushes, ['$inbox/o.apk.part', '$inbox/opendash-release.json.part'], reason: 'the APK first, the release file last');
      expect(adb.log.last, contains('am broadcast'));
      expect(jsonDecode(utf8.decode(adb.pushedBytes['$inbox/opendash-release.json.part']!))['manual'], isFalse);
      expect(notes, ['OpenDash 0.2.2 is on your scooter', "Install it from the dashboard's home screen when you're parked."]);
      expect(updateNoteOf(notes.first), UpdateNote.openDash, reason: 'it replaces the notice that the build is available');
      expect(adb.log.where((l) => l.contains('install') || l.contains('reboot') || l.contains('force-stop') || l.contains('uninstall')), isEmpty);
    });

    test('a scooter that would have to ask its rider is left alone', () async {
      final prefs = await _prefs();
      final held = await _held(prefs, dir);
      final adb = scooter()..known['10.0.0.5'] = ConnectOutcome.unauthorized;
      final out = await sendInBackground(prefs, adb, held, dir, discover: none, notify: (_, _) async => fail('no notice'));
      expect(out, 'the scooter does not allow this phone yet');
      expect(adb.log.where((l) => !l.startsWith('connectKnown')), isEmpty);
    });

    test('nothing is sent unless OpenDash wants it', () async {
      for (final (accepts, staged) in [
        (_acceptsJson(auto: false), null),
        (_acceptsJson(installed: 2050), null),
        (_acceptsJson(skipped: 2050), null),
        ('', null),
        (_acceptsJson(), '{"build":2050}'),
      ]) {
        final prefs = await _prefs();
        final held = await _held(prefs, dir);
        final adb = scooter(accepts: accepts, staged: staged)..known['10.0.0.5'] = ConnectOutcome.ok;
        final out = await sendInBackground(prefs, adb, held, dir, discover: none, notify: (_, _) async => fail('no notice'));
        expect(out, startsWith('not wanted'), reason: accepts);
        expect(adb.log.where((l) => l.startsWith('push')), isEmpty);
      }
    });

    test('a companion skip counts too', () async {
      final prefs = await _prefs();
      await prefs.setSkippedOpenDash(2050);
      final held = await _held(prefs, dir);
      final adb = scooter()..known['10.0.0.5'] = ConnectOutcome.ok;
      expect(await sendInBackground(prefs, adb, held, dir, discover: none, notify: (_, _) async {}), startsWith('not wanted'));
    });

    test('the last known address first, then an Ola head unit found by mDNS', () async {
      final prefs = await _prefs(recents: const [
        Recent('10.0.0.5', addresses: ['10.0.0.5', 'fe80::1%wlan0'], build: 2041, seen: 1),
        Recent('10.0.0.9', build: 2041, seen: 5),
      ]);
      final held = await _held(prefs, dir);
      final adb = scooter()..known['192.168.1.20'] = ConnectOutcome.ok;
      Stream<DiscoveredDevice> found() => Stream.fromIterable([
            DiscoveredDevice(addresses: const [Addr('192.168.1.30')], diagnostics: false),
            DiscoveredDevice(addresses: const [Addr('192.168.1.20')], diagnostics: true),
          ]);
      expect(await sendInBackground(prefs, adb, held, Directory('${dir.path}/s'), discover: found, notify: (_, _) async {}), 'sent 2050');
      expect(adb.log.where((l) => l.startsWith('connectKnown')),
          ['connectKnown 10.0.0.9', 'connectKnown 10.0.0.5', 'connectKnown fe80::1%wlan0', 'connectKnown 192.168.1.20'],
          reason: 'a device that is no head unit is not dialled');
    });

    test('gives up at the time limit', () async {
      final prefs = await _prefs();
      final held = await _held(prefs, dir);
      final adb = scooter()..known['10.0.0.5'] = ConnectOutcome.ok;
      adb.beforeShell = (_) => Completer<void>().future;
      final out = await sendInBackground(prefs, adb, held, dir,
          discover: none, notify: (_, _) async => fail('no notice'), budget: const Duration(milliseconds: 50));
      expect(out, 'gave up after 0 min');
    });
  });

  group('deliverInBackground', () {
    BackgroundPlatform platform(FakeAdb adb, {bool wifi = true, bool unmetered = true, bool foreground = false, List<String>? offered, List<String>? log}) => (
          adb: adb,
          network: () async => NetworkState(wifi: wifi, unmetered: unmetered),
          appInForeground: () async => foreground,
          inspect: (_) async => _official(),
          dir: dir,
          discover: () => const Stream.empty(),
          offer: (h) async {
            offered?.add('${h.release.build}');
            return null;
          },
          log: (l) => log?.add(l),
        );

    final client = MockClient((_) async => http.Response.bytes(_apk, 200));
    final later = DateTime.now().add(const Duration(minutes: 9));

    test('downloads, sends, then offers on the local network', () async {
      final prefs = await _prefs();
      final adb = FakeAdb(answers: {'cat $kOpenDashInbox/accepts.json': _acceptsJson()})..known['10.0.0.5'] = ConnectOutcome.ok;
      final offered = <String>[];
      final notes = <String>[];
      await deliverInBackground(
          prefs: prefs, client: client, latest: _rel(), platform: platform(adb, offered: offered), notify: (t, _) async => notes.add(t), deadline: later);
      expect(heldBuild(prefs)!.release.build, 2050);
      expect(notes, ['OpenDash 0.2.2 is on your scooter']);
      expect(offered, ['2050']);
    });

    test('nothing reaches the scooter or the network with the setting off, or while the app is open', () async {
      for (final (off, foreground) in [(true, false), (false, true)]) {
        final prefs = await _prefs();
        if (off) await prefs.setSendInBackground(false);
        final adb = FakeAdb()..known['10.0.0.5'] = ConnectOutcome.ok;
        final offered = <String>[];
        await deliverInBackground(
            prefs: prefs,
            client: client,
            latest: _rel(),
            platform: platform(adb, offered: offered, foreground: foreground),
            notify: (_, _) async => fail('no notice'),
            deadline: later);
        expect(heldBuild(prefs), isNotNull, reason: 'the download still happens');
        expect(adb.log, isEmpty);
        expect(offered, isEmpty);
      }
    });

    test('on mobile data: no download, and no offer off Wi-Fi', () async {
      final prefs = await _prefs();
      final adb = FakeAdb();
      final offered = <String>[];
      await deliverInBackground(
          prefs: prefs, client: client, latest: _rel(), platform: platform(adb, wifi: false, unmetered: false, offered: offered),
          notify: (_, _) async {}, deadline: later);
      expect(heldBuild(prefs), isNull);
      expect(offered, isEmpty);
    });

    // 2026-12-14: the build kept for the scooter was sent while the phone
    // already knew of newer ones, so the rider stepped through each beta.
    test('a kept build that a newer release has passed is neither sent nor offered, and is let go', () async {
      final prefs = await _prefs();
      final held = await _held(prefs, dir, r: _rel(build: 2045));
      final adb = FakeAdb(answers: {'cat $kOpenDashInbox/accepts.json': _acceptsJson()})..known['10.0.0.5'] = ConnectOutcome.ok;
      final offered = <String>[];
      final log = <String>[];
      await deliverInBackground(
          prefs: prefs, client: client, latest: _rel(), platform: platform(adb, wifi: true, unmetered: false, offered: offered, log: log),
          notify: (_, _) async => fail('nothing is sent'), deadline: later);
      expect(adb.log, isEmpty);
      expect(offered, isEmpty);
      expect(heldBuild(prefs), isNull);
      expect(held.apk.existsSync(), isFalse);
      expect(log, ['background: kept 2045 is not the newest (2050), let go']);
    });

    test('with no answer about the newest, the kept build waits', () async {
      final prefs = await _prefs();
      await _held(prefs, dir);
      final adb = FakeAdb(answers: {'cat $kOpenDashInbox/accepts.json': _acceptsJson()})..known['10.0.0.5'] = ConnectOutcome.ok;
      final offered = <String>[];
      await deliverInBackground(
          prefs: prefs, client: client, latest: null, platform: platform(adb, offered: offered),
          notify: (_, _) async => fail('nothing is sent'), deadline: later);
      expect(adb.log, isEmpty);
      expect(offered, isEmpty);
      expect(heldBuild(prefs), isNotNull, reason: 'kept for a run that knows it is the newest');
    });

    // 2026-12-14: a rider who put the scooter back on stable while the phone
    // was away went on being told of betas: the run read the channel and
    // dropped it.
    test('the channel the scooter is on is kept from every visit, even when nothing is wanted', () async {
      final prefs = await _prefs();
      await prefs.setLastScooterBeta(true);
      await _held(prefs, dir, r: _rel(prerelease: true));
      final adb = FakeAdb(answers: {'cat $kOpenDashInbox/accepts.json': jsonEncode({'auto': true, 'installed': 2041, 'skipped': 0, 'beta': false})})
        ..known['10.0.0.5'] = ConnectOutcome.ok;
      await deliverInBackground(
          prefs: prefs, client: client, latest: _rel(prerelease: true), platform: platform(adb),
          notify: (_, _) async => fail('a beta is not sent to a stable OpenDash'), deadline: later);
      expect(prefs.lastScooterBeta, isFalse);
    });

    test('a kept build that is not the newest on this channel is let go, a newer or an older one', () async {
      final prefs = await _prefs();
      final held = await _held(prefs, dir, r: _rel(build: 2060, prerelease: true));
      final log = <String>[];
      await deliverInBackground(
          prefs: prefs, client: client, latest: _rel(), platform: platform(FakeAdb(), wifi: true, unmetered: false, log: log),
          notify: (_, _) async => fail('nothing is sent'), deadline: later);
      expect(heldBuild(prefs), isNull);
      expect(held.apk.existsSync(), isFalse);
      expect(log, ['background: kept 2060 is not the newest (2050), let go']);
    });

    test("the app's own check lets go only of a build a newer release has passed", () async {
      final prefs = await _prefs();
      await _held(prefs, dir, r: _rel(build: 2060, prerelease: true));
      final kept = await dropSuperseded(prefs, heldBuild(prefs), _rel());
      expect(kept, isNotNull, reason: 'away from the scooter it may look on another channel');
      expect(await dropSuperseded(prefs, kept, _rel(build: 2070)), isNull);
    });

    test('the setting is on by default', () async => expect((await _prefs()).sendInBackground, isTrue));
  });

  group('the LAN offer', () {
    late HttpServer server;
    late HeldBuild held;

    setUp(() async {
      final prefs = await _prefs();
      held = await _held(prefs, dir);
      server = await serveUpdate(held.apk, lanReleaseJson(held.release), address: InternetAddress.loopbackIPv4);
    });
    tearDown(() => server.close(force: true));

    Future<http.Response> get(String path, {String method = 'GET'}) async {
      final c = http.Client();
      try {
        final req = http.Request(method, Uri.parse('http://127.0.0.1:${server.port}$path'));
        return await http.Response.fromStream(await c.send(req));
      } finally {
        c.close();
      }
    }

    test('serves the release file and the APK', () async {
      final json = await get(kLanReleasePath);
      expect(json.statusCode, 200);
      expect(jsonDecode(json.body), {'version': '0.2.2', 'build': 2050, 'apk': 'o.apk', 'sha256': _sha, 'notes': 'n', 'published': '', 'manual': false});
      final apk = await get(kLanApkPath);
      expect(apk.statusCode, 200);
      expect(apk.bodyBytes, _apk);
      expect(apk.headers['content-length'], '${_apk.length}');
    });

    test('serves nothing else', () async {
      for (final path in ['/', '/v1', '/v1/', '/v1/opendash.apk/', '/v1/other.apk', '/v2/opendash.apk', '/../o.apk', '/v1/opendash-release.json.part']) {
        expect((await get(path)).statusCode, 404, reason: path);
      }
      expect((await get(kLanApkPath, method: 'POST')).statusCode, 404);
      expect((await get(kLanApkPath, method: 'HEAD')).statusCode, 404);
    });

    test('the paths and TXT keys are those OpenDash browses for', () {
      expect(kLanServiceType, '_opendash-update._tcp');
      expect(kLanServiceName, 'OpenDash update');
      expect([kLanReleasePath, kLanApkPath], ['/v1/opendash-release.json', '/v1/opendash.apk']);
      final txt = lanTxt(held.release, 64).map((k, v) => MapEntry(k, utf8.decode(v)));
      expect(txt, {'v': '1', 'build': '2050', 'sha': _sha, 'size': '64'});
    });

    test('the release file fits in 4 KB, long notes shortened', () {
      final long = Release(version: '0.2.2', build: 2050, sha256: _sha, apkUrl: '', apkName: 'o.apk', notes: 'é' * 8000);
      final bytes = lanReleaseJson(long);
      expect(bytes.length, lessThanOrEqualTo(4096));
      expect((jsonDecode(utf8.decode(bytes)) as Map)['build'], 2050);
    });
  });

  test('the adb interface keeps a connect that never asks the rider', () {
    expect(FakeAdb().connectKnown, isA<Future<ConnectOutcome> Function(String)>());
  });
}
