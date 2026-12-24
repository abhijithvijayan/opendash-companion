import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/flows.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/scooter/channel_handoff.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/theme_handoff.dart';
import 'package:opendash_companion/usage/companion_usage.dart' show kUsageProofBits;

import 'fake_adb.dart';

final _bytes = List.filled(64, 1);
final _sha = sha256.convert(_bytes).toString();
final _client = MockClient((_) async => http.Response.bytes(_bytes, 200));

Release _rel(String sha) => Release(
  version: '0.2.2',
  build: 2050,
  sha256: sha,
  apkUrl: 'https://dl/o.apk',
  apkName: 'o.apk',
);

ApkInfo _info(String cert) => ApkInfo(
  packageName: kOpenDashPackage,
  versionName: '0.2.2',
  versionCode: 2050,
  certSha256: [cert],
);

/// The report's proof of work at full strength (22 bits) takes seconds and,
/// from its random start, sometimes past the test timeout on CI.
const _proofBits = 4;

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp());

  test('an official download is installed', () async {
    final adb = FakeAdb(answers: {'am start': 'Status: ok'});
    final op = githubInstallOps(
      adb,
      _client,
      _rel(_sha),
      dir,
      inspect: (_) async => _info(kOpenDashCertSha256),
      makeHome: true,
    );
    final steps = await op.run().last;
    expect(steps.map((s) => s.id).take(2), ['download', 'verify']);
    expect(steps.every((s) => s.state == StepState.done), isTrue);
    expect(
      adb.log.where((c) => c.startsWith('install ')).single,
      startsWith('install ${dir.path}/o.apk'),
    );
  });

  test('the theme picked here goes with a GitHub install, and a failed one does not fail it', () async {
    for (final refuse in [false, true]) {
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => refuse && cmd.startsWith('mv ') ? ShellReply(output: 'no', exitCode: 1) : null,
      );
      final op = githubInstallOps(
        adb,
        _client,
        _rel(_sha),
        dir,
        inspect: (_) async => _info(kOpenDashCertSha256),
        makeHome: true,
        theme: themeHandoffStep(adb, 'apex', inboxThere: true, poll: Duration.zero),
      );
      final steps = await op.run().last;
      expect(op.failed, isFalse);
      expect(steps.map((s) => s.id).toList().sublist(steps.length - 2), ['theme', 'launch']);
      expect(steps.firstWhere((s) => s.id == 'theme').state, refuse ? StepState.warning : StepState.done);
      expect(steps.last.state, StepState.done);
    }
  });

  test('the channel picked here goes with a GitHub install, and a failed one does not fail it', () async {
    for (final refuse in [false, true]) {
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => refuse && cmd.startsWith('mv ') ? ShellReply(output: 'no', exitCode: 1) : null,
      );
      final op = githubInstallOps(
        adb,
        _client,
        _rel(_sha),
        dir,
        inspect: (_) async => _info(kOpenDashCertSha256),
        makeHome: true,
        channel: channelHandoffStep(adb, true, inboxThere: true, poll: Duration.zero),
      );
      final steps = await op.run().last;
      expect(op.failed, isFalse);
      expect(steps.map((s) => s.id).toList().sublist(steps.length - 2), ['channel', 'launch']);
      expect(steps.firstWhere((s) => s.id == 'channel').state, refuse ? StepState.warning : StepState.done);
      expect(steps.last.state, StepState.done);
    }
  });

  group('the install report', () {
    const url = 'https://usage.invalid/v1/ping';
    const pending = '$kOpenDashInbox/usage-pending.json';
    const accepts = 'cat $kOpenDashInbox/accepts.json';
    String answer({
      int installed = 2050,
      bool enabled = true,
      bool counted = false,
      String to = url,
      bool usage = true,
      String model = 'type 6',
      String? theme,
    }) => jsonEncode({
      'v': 1,
      'auto': false,
      'installed': installed,
      'skipped': 0,
      if (usage)
        'usage': {
          'enabled': enabled,
          'counted': counted,
          'url': to,
          'payload': {
            'v': 2,
            'app': '0.2.2',
            'build': 2050,
            'stock': '5.0.4',
            'model': model,
            'theme': ?theme,
            'vin': 'SECRET',
            'week': '',
            'new': true,
          },
        },
    });

    late List<http.Request> posts;
    late int postStatus;
    late http.Client client;
    setUp(() {
      // This test's own list: a report still running from an earlier test
      // can never land in it.
      final mine = posts = <http.Request>[];
      postStatus = 204;
      client = MockClient((req) async {
        if (req.method != 'POST') return http.Response.bytes(_bytes, 200);
        mine.add(req);
        return http.Response('', postStatus);
      });
    });

    Operation install(FakeAdb adb, {http.Client? via}) => githubInstallOps(
      adb,
      via ?? client,
      _rel(_sha),
      dir,
      inspect: (_) async => _info(kOpenDashCertSha256),
      makeHome: true,
      usagePingUrl: url,
      usagePoll: Duration.zero,
      usageProofBits: _proofBits,
    );

    /// An install from a file with [usage] as its report.
    Operation fromFile(FakeAdb adb, UsageSteps usage) => installOps(
      adb,
      '/c/o.apk',
      makeHome: true,
      beforeLaunch: usage.prepare,
      afterwards: usage.report,
      cleanup: usage.abandon,
    );

    /// The steps the rider sees, then what the report put in the app's log.
    Future<(List<OpStep>, String?)> runAll(Operation op) async {
      final steps = await op.run().last;
      return (steps, await op.background);
    }

    OpStep step(List<OpStep> steps, String id) =>
        steps.singleWhere((s) => s.id == id);

    /// What the marker on the scooter says once everything has run.
    Map<String, Object?> marker(FakeAdb adb) =>
        jsonDecode(String.fromCharCodes(adb.pushedBytes['$pending.part']!))
            as Map<String, Object?>;

    bool cleared(FakeAdb adb) =>
        adb.log.any((c) => c.endsWith('&& rm -f $pending $pending.part'));

    int reads(FakeAdb adb) => adb.log.where((c) => c == accepts).length;

    test('a successful install sends the first ping and leaves an accepted dedupe marker', () async {
      final adb = FakeAdb(answers: {accepts: answer(), 'am start': 'Status: ok'});
      final (steps, note) = await runAll(install(adb));
      expect(steps.map((s) => s.id), isNot(contains('usage')));
      expect(steps.last.id, 'launch');
      expect(steps.every((s) => s.state == StepState.done), isTrue);
      expect(note, 'install report: sent (204)');
      bool marks(String line) =>
          line.startsWith('push ') && line.contains('usage-pending.json.part');
      expect(adb.log.where(marks), hasLength(3));
      expect(
        adb.log.indexWhere(marks),
        lessThan(adb.log.indexWhere((line) => line.contains('am start'))),
      );
      expect(marker(adb)['accepted'], isTrue);
      expect(cleared(adb), isFalse);
      final body = jsonDecode(marker(adb)['body'] as String) as Map<String, Object?>;
      expect(posts.single.body, marker(adb)['body']);
      final ping = jsonDecode(body['ping'] as String) as Map<String, Object?>;
      expect(ping['new'], isTrue);
      expect(ping['stock'], '5.0.4');
      expect(ping['week'], matches(RegExp(r'^\d{4}-W\d\d$')));
      expect(ping.keys, isNot(contains('vin')));
      expect(body['n'], isA<int>());
      final digest = sha256
          .convert(utf8.encode('${body['ping']}:${body['n']}'))
          .bytes;
      var leadingZeroBits = 0;
      for (final byte in digest) {
        if (byte == 0) {
          leadingZeroBits += 8;
        } else {
          leadingZeroBits += 8 - byte.bitLength;
          break;
        }
      }
      expect(leadingZeroBits, greaterThanOrEqualTo(_proofBits));
    });

    test('a report is proved at the strength the server asks for', () {
      expect(kUsageProofBits, 22);
    });

    test('the install is over before the report: it runs after, and nothing holds the rider', () async {
      final answered = Completer<http.Response>();
      final adb = FakeAdb(answers: {accepts: answer(), 'am start': 'Status: ok'});
      final op = install(
        adb,
        via: MockClient((req) => req.method == 'POST' ? answered.future : Future.value(http.Response.bytes(_bytes, 200))),
      );
      final steps = await op.run().last;
      expect(steps.every((s) => s.state == StepState.done), isTrue);
      var reported = false;
      unawaited(op.background!.then((_) => reported = true));
      await pumpEventQueue();
      expect(reported, isFalse);
      answered.complete(http.Response('', 204));
      expect(await op.background, 'install report: sent (204)');
      expect(marker(adb)['accepted'], isTrue);
    });

    test('a marker is only ever lifted when it is still the one this install left', () async {
      final adb = FakeAdb(answers: {accepts: answer(enabled: false), 'am start': 'Status: ok'});
      await runAll(install(adb));
      final created = marker(adb)['created'];
      expect(created, isA<int>());
      expect(adb.log, contains('grep -q \'"created":$created\' $pending && rm -f $pending $pending.part'));
    });

    test('nothing is sent, and the hold is lifted, when there is nothing to report', () async {
      for (final a in [
        answer(enabled: false),
        answer(counted: true),
        answer(to: 'https://elsewhere.invalid/ping'),
      ]) {
        final adb = FakeAdb(answers: {accepts: a, 'am start': 'Status: ok'});
        final (steps, note) = await runAll(install(adb));
        expect(steps.every((s) => s.state == StepState.done), isTrue, reason: a);
        expect(note, 'install report: nothing to send', reason: a);
        expect(posts, isEmpty, reason: a);
        expect(adb.log.last, endsWith('&& rm -f $pending $pending.part'), reason: a);
      }
    });

    test('an OpenDash that publishes no usage answer ends the wait at once', () async {
      final adb = FakeAdb(
        answers: {accepts: answer(usage: false), 'am start': 'Status: ok'},
      );
      final (_, note) = await runAll(install(adb));
      expect(note, 'install report: nothing to send');
      expect(reads(adb), 1);
      expect(posts, isEmpty);
      expect(cleared(adb), isTrue);
    });

    test('a failed preparation is a warning: OpenDash is still started, and nothing is reported', () async {
      final adb = FakeAdb(
        answers: {accepts: answer(), 'am start': 'Status: ok'},
        onShell: (cmd) => cmd.startsWith('rm -f $kOpenDashInbox/accepts.json')
            ? ShellReply(output: 'rm: Permission denied', exitCode: 1)
            : null,
      );
      final (steps, note) = await runAll(install(adb));
      expect(step(steps, 'usage_prepare').state, StepState.warning);
      expect(step(steps, 'launch').state, StepState.done);
      expect(note, contains('not prepared'));
      expect(adb.log, isNot(contains(accepts)));
      expect(adb.pushedBytes, isEmpty);
      expect(posts, isEmpty);
    });

    test('the answer of the previous run is removed before OpenDash is started', () async {
      final adb = FakeAdb(
        answers: {accepts: answer(usage: false), 'am start': 'Status: ok'},
      );
      await runAll(install(adb));
      final removed = adb.log.indexOf('rm -f $kOpenDashInbox/accepts.json');
      final started = adb.log.indexWhere((c) => c.startsWith('am start'));
      expect(removed, greaterThanOrEqualTo(0));
      expect(removed, lessThan(started));
      expect(adb.log.indexOf(accepts), greaterThan(started));
    });

    test('an answer naming another build is never reported, and the wait is capped', () async {
      final adb = FakeAdb(
        answers: {accepts: answer(installed: 2041), 'am start': 'Status: ok'},
      );
      final (_, note) = await runAll(install(adb));
      expect(note, contains('no answer'));
      expect(reads(adb), 6);
      expect(posts, isEmpty);
      expect(cleared(adb), isTrue);
    });

    test('the whole wait is capped in time, however slowly the scooter answers', () async {
      final adb = FakeAdb(answers: {accepts: answer(model: ''), 'am start': 'Status: ok'});
      final usage = companionUsageSteps(
        adb,
        proofBits: _proofBits,
        client,
        url: url,
        poll: const Duration(milliseconds: 40),
        wait: const Duration(milliseconds: 100),
      )!;
      final (_, note) = await runAll(fromFile(adb, usage));
      expect(note, 'install report: sent (204)');
      expect(reads(adb), lessThanOrEqualTo(3));
    });

    test('a first install makes no folder of its own, and holds OpenDash once it has made one', () async {
      var started = false;
      final adb = FakeAdb(
        answers: {accepts: answer(), 'am start': 'Status: ok'},
        onShell: (cmd) {
          if (cmd.startsWith('am start')) started = true;
          return cmd == '[ -d $kOpenDashInbox ]' && !started
              ? ShellReply(output: '', exitCode: 1)
              : null;
        },
      );
      final (steps, _) = await runAll(install(adb));
      expect(step(steps, 'usage_prepare').state, StepState.done);
      expect(adb.log.any((c) => c.contains('mkdir')), isFalse);
      final launch = adb.log.indexWhere((c) => c.startsWith('am start'));
      expect(
        adb.log.take(launch).any((c) => c.contains(kOpenDashInbox) && !c.startsWith('[ -d ')),
        isFalse,
      );
      expect(adb.log.where((c) => c.startsWith('push ') && c.contains('usage-pending')), hasLength(3));
      expect(marker(adb)['accepted'], isTrue);
      expect(posts, hasLength(1));
    });

    test('a refused report stays on the scooter, not accepted, for OpenDash to retry', () async {
      postStatus = 503;
      final adb = FakeAdb(answers: {accepts: answer(), 'am start': 'Status: ok'});
      final (_, note) = await runAll(install(adb));
      expect(note, contains('staged for OpenDash'));
      expect(posts, hasLength(1));
      expect(marker(adb)['accepted'], isFalse);
      expect(marker(adb)['body'], posts.single.body);
      expect(cleared(adb), isFalse);
    });

    test('a theme picked here is waited for, so the first report does not count Classic', () async {
      var n = 0;
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => cmd == accepts ? ShellReply(output: answer(theme: ++n < 3 ? 'classic' : 'apex'), exitCode: 0) : null,
      );
      final usage = companionUsageSteps(adb, client, proofBits: _proofBits, url: url, poll: Duration.zero, theme: 'apex')!;
      await runAll(fromFile(adb, usage));
      final ping = jsonDecode((jsonDecode(posts.single.body) as Map)['ping'] as String) as Map;
      expect(ping['theme'], 'apex');
      expect(n, 3);
    });

    // 2026-11-30: Classic sent, kept by OpenDash, then Apex kept on the
    // scooter; the report waited for Classic until it gave up.
    test('a theme kept on the scooter after the one sent is reported at once, never waited out', () async {
      var n = 0;
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => cmd == accepts
            ? ShellReply(output: ++n == 1 ? answer(theme: 'classic', model: '') : answer(theme: 'apex'), exitCode: 0)
            : null,
      );
      final usage = companionUsageSteps(adb, client, proofBits: _proofBits, url: url, poll: Duration.zero, theme: 'classic')!;
      await runAll(fromFile(adb, usage));
      final ping = jsonDecode((jsonDecode(posts.single.body) as Map)['ping'] as String) as Map;
      expect(ping['theme'], 'apex');
      expect(n, 2);
    });

    test('a theme the scooter never takes is waited for only to the cap, then what it has goes', () async {
      final adb = FakeAdb(answers: {accepts: answer(theme: 'classic'), 'am start': 'Status: ok'});
      final usage = companionUsageSteps(adb, client, proofBits: _proofBits, url: url, poll: Duration.zero, wait: const Duration(minutes: 5), theme: 'apex')!;
      await runAll(fromFile(adb, usage));
      final ping = jsonDecode((jsonDecode(posts.single.body) as Map)['ping'] as String) as Map;
      expect(ping['theme'], 'classic');
      expect(reads(adb), 6);
    });

    Future<Map> reportWith(String Function(int read) answerFor) async {
      var n = 0;
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => cmd == accepts ? ShellReply(output: answerFor(++n), exitCode: 0) : null,
      );
      // The read cap decides here, not the clock: a loaded test run can
      // take longer than the 10 s the scooter is given.
      final usage = companionUsageSteps(adb, client, proofBits: _proofBits, url: url, poll: Duration.zero, wait: const Duration(minutes: 5))!;
      final (_, note) = await runAll(fromFile(adb, usage));
      expect(note, 'install report: sent (204)');
      return {
        'reads': n,
        'ping': jsonDecode((jsonDecode(posts.single.body) as Map)['ping'] as String) as Map,
      };
    }

    // To 2026-11-30, 19 % of first reports on MoveOS 5 had no model against
    // 7 % of weekly ones: the report went as soon as the stock build was
    // known, a moment before the scooter said what it is.
    test('the scooter model is waited for a little, so the first report names it', () async {
      final r = await reportWith((read) => answer(model: read < 3 ? '' : 'type 6'));
      expect((r['ping'] as Map)['model'], 'type 6');
    });

    test('a scooter that never says its model is reported without one, after a short wait', () async {
      final r = await reportWith((_) => answer(model: ''));
      expect((r['ping'] as Map)['model'], '');
      expect(r['reads'], 6);
    });

    test('a report that gets no answer is given up, and stays for OpenDash to retry', () async {
      final adb = FakeAdb(answers: {accepts: answer(), 'am start': 'Status: ok'});
      final usage = companionUsageSteps(
        adb,
        proofBits: _proofBits,
        MockClient((_) => Completer<http.Response>().future),
        url: url,
        poll: Duration.zero,
        timeout: const Duration(milliseconds: 20),
      )!;
      final (_, note) = await runAll(fromFile(adb, usage));
      expect(note, contains('staged for OpenDash'));
      expect(marker(adb)['accepted'], isFalse);
      expect(cleared(adb), isFalse);
    });

    test('a link lost while waiting leaves the hold for OpenDash, which times it out and reports', () async {
      var started = false;
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) {
          if (cmd.startsWith('am start')) started = true;
          if (started && cmd.contains('usage-pending')) throw const AdbFailure('Lost the connection to the scooter.');
          if (cmd == accepts) throw const AdbFailure('Lost the connection to the scooter.');
          return null;
        },
      );
      final (steps, note) = await runAll(install(adb));
      expect(steps.every((s) => s.state == StepState.done), isTrue);
      expect(note, contains('stopped'));
      expect(marker(adb)['preparing'], isTrue);
      expect(posts, isEmpty);
    });

    test('a cancelled install never reports, and lifts the hold', () async {
      late Operation op;
      final adb = FakeAdb(
        answers: {accepts: answer(), 'am start': 'Status: ok'},
        onShell: (cmd) {
          if (cmd.startsWith('am start')) op.cancel();
          return null;
        },
      );
      op = install(adb);
      final steps = await op.run().last;
      expect(step(steps, 'launch').state, StepState.cancelled);
      expect(op.background, isNull);
      expect(adb.log, isNot(contains(accepts)));
      expect(posts, isEmpty);
      expect(cleared(adb), isTrue);
    });

    test('an install that never starts OpenDash lifts the hold', () async {
      final adb = FakeAdb(answers: {accepts: answer(), 'am start': 'Error: no'});
      final op = install(adb);
      final steps = await op.run().last;
      expect(step(steps, 'launch').state, StepState.failed);
      expect(op.background, isNull);
      expect(cleared(adb), isTrue);
    });
  });

  test('a checksum mismatch never reaches the scooter', () async {
    final adb = FakeAdb();
    final op = githubInstallOps(
      adb,
      _client,
      _rel('00'),
      dir,
      inspect: (_) async => _info(kOpenDashCertSha256),
      makeHome: true,
    );
    final steps = await op.run().last;
    expect(steps.firstWhere((s) => s.id == 'verify').state, StepState.failed);
    expect(adb.log, isEmpty);
  });

  test('a download signed by another key never reaches the scooter', () async {
    final adb = FakeAdb();
    final op = githubInstallOps(
      adb,
      _client,
      _rel(_sha),
      dir,
      inspect: (_) async => _info('ff'),
      makeHome: true,
    );
    await op.run().last;
    expect(adb.log, isEmpty);
  });

  test('the companion update is verified against its own pin before Android sees it', () async {
    final handed = <String>[];
    final op = companionUpdateOps(
      _client,
      _rel(_sha),
      dir,
      inspect: (_) async => ApkInfo(
        packageName: kCompanionPackage,
        versionName: '',
        versionCode: 2,
        certSha256: ['ab'],
      ),
      pinnedCert: 'ab',
      handOff: (p) async => handed.add(p),
    );
    expect(op.onScooter, isFalse, reason: 'it all happens on the phone');
    final steps = await op.run().last;
    expect(steps.every((s) => s.state == StepState.done), isTrue);
    expect(handed.single, '${dir.path}/o.apk');
  });

  test(
    'a companion update with the wrong key is not handed to Android',
    () async {
      final handed = <String>[];
      final op = companionUpdateOps(
        _client,
        _rel(_sha),
        dir,
        inspect: (_) async => ApkInfo(
          packageName: kCompanionPackage,
          versionName: '',
          versionCode: 2,
          certSha256: ['cd'],
        ),
        pinnedCert: 'ab',
        handOff: (p) async => handed.add(p),
      );
      await op.run().last;
      expect(handed, isEmpty);
    },
  );

  test('a stalled download fails its step with a plain message', () async {
    final client = MockClient.streaming(
      (req, body) async =>
          http.StreamedResponse(StreamController<List<int>>().stream, 200),
    );
    final adb = FakeAdb();
    final op = githubInstallOps(
      adb,
      client,
      _rel(_sha),
      dir,
      inspect: (_) async => _info(kOpenDashCertSha256),
      makeHome: true,
      idleTimeout: const Duration(milliseconds: 100),
    );
    final steps = await op.run().last;
    final d = steps.firstWhere((s) => s.id == 'download');
    expect(d.state, StepState.failed);
    expect(d.detail, 'The download stopped. Check the internet connection.');
    expect(adb.log, isEmpty);
  });

  test('sending stages the APK, then the release file last', () async {
    final adb = FakeAdb();
    final rel = Release(
      version: '0.2.2',
      build: 2050,
      sha256: _sha,
      apkUrl: 'https://dl/o.apk',
      apkName: 'o.apk',
      notes: 'Notes.',
      published: '2026-11-30',
    );
    final steps = await sendToScooterOps(
      adb,
      _client,
      rel,
      dir,
      inspect: (_) async => _info(kOpenDashCertSha256),
      manual: true,
    ).run().last;
    expect(steps.every((s) => s.state == StepState.done), isTrue);
    const inbox =
        '/sdcard/Android/data/in.abhijithvijayan.opendash/files/companion/incoming';
    expect(adb.log, [
      'rm -rf $inbox && mkdir -p $inbox',
      'push ${dir.path}/o.apk $inbox/o.apk.part',
      'mv $inbox/o.apk.part $inbox/o.apk',
      'push ${dir.path}/opendash-release.json $inbox/opendash-release.json.part',
      'mv $inbox/opendash-release.json.part $inbox/opendash-release.json',
      // Last: OpenDash looks now, the release file being there.
      'timeout 4 am broadcast -a in.abhijithvijayan.opendash.LOOK_INBOX -n in.abhijithvijayan.opendash/.CompanionQueryReceiver',
    ]);
    final json = String.fromCharCodes(
      adb.pushedBytes['$inbox/opendash-release.json.part']!,
    );
    expect(json, contains('"build":2050'));
    expect(json, contains('"sha256":"$_sha"'));
    expect(json, contains('"apk":"o.apk"'));
    expect(json, contains('"notes":"Notes."'));
  });

  test('a send the rider asked for says so; one the app made by itself does not', () async {
    final rel = Release(
      version: '0.2.2',
      build: 2050,
      sha256: _sha,
      apkUrl: 'https://dl/o.apk',
      apkName: 'o.apk',
    );
    const sent =
        '/sdcard/Android/data/in.abhijithvijayan.opendash/files/companion/incoming/opendash-release.json.part';
    final asked = FakeAdb();
    await sendToScooterOps(
      asked,
      _client,
      rel,
      dir,
      inspect: (_) async => _info(kOpenDashCertSha256),
      manual: true,
    ).run().last;
    expect(
      String.fromCharCodes(asked.pushedBytes[sent]!),
      contains('"manual":true'),
    );
    final auto = FakeAdb();
    await sendToScooterOps(
      auto,
      _client,
      rel,
      dir,
      inspect: (_) async => _info(kOpenDashCertSha256),
      manual: false,
    ).run().last;
    expect(
      String.fromCharCodes(auto.pushedBytes[sent]!),
      contains('"manual":false'),
    );
  });

  test('a send that fails the check never reaches the scooter', () async {
    final adb = FakeAdb();
    await sendToScooterOps(
      adb,
      _client,
      _rel('00'),
      dir,
      inspect: (_) async => _info(kOpenDashCertSha256),
      manual: true,
    ).run().last;
    expect(adb.log, isEmpty);
  });

  group('no APK is left behind', () {
    List<String> left() => [for (final f in dir.listSync()) f.path];

    test('after an install', () async {
      await githubInstallOps(
        FakeAdb(),
        _client,
        _rel(_sha),
        dir,
        inspect: (_) async => _info(kOpenDashCertSha256),
        makeHome: true,
      ).run().last;
      expect(left(), isEmpty);
    });

    test('after an install the scooter refused', () async {
      final op = githubInstallOps(
        FakeAdb(
          installError: InstallFailure(
            'Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]',
          ),
        ),
        _client,
        _rel(_sha),
        dir,
        inspect: (_) async => _info(kOpenDashCertSha256),
        makeHome: true,
      );
      await op.run().last;
      expect(op.failed, isTrue);
      expect(left(), isEmpty);
    });

    test('after a send', () async {
      await sendToScooterOps(
        FakeAdb(),
        _client,
        _rel(_sha),
        dir,
        inspect: (_) async => _info(kOpenDashCertSha256),
        manual: true,
      ).run().last;
      expect(left(), isEmpty);
    });

    test('after the companion update is handed to Android, which has read it by then', () async {
      var existed = false;
      await companionUpdateOps(
        _client,
        _rel(_sha),
        dir,
        inspect: (_) async => ApkInfo(
          packageName: kCompanionPackage,
          versionName: '0.2.2',
          versionCode: 2050,
          certSha256: ['aa'],
        ),
        pinnedCert: 'aa',
        handOff: (p) async => existed = File(p).existsSync(),
      ).run().last;
      expect(existed, isTrue);
      expect(left(), isEmpty);
    });

    test(
      'leftovers from an earlier download are cleared by the next one',
      () async {
        File('${dir.path}/opendash-0.1.0.apk').writeAsBytesSync([1]);
        await githubInstallOps(
          FakeAdb(),
          _client,
          _rel(_sha),
          dir,
          inspect: (_) async => _info(kOpenDashCertSha256),
          makeHome: true,
        ).run().last;
        expect(left(), isEmpty);
      },
    );
  });

  test('a failed update or install says where to get the release by hand, and what to do with it', () {
    Release from(String apk) => Release(version: '0.2.2', build: 2050, sha256: _sha, apkUrl: apk, apkName: 'o.apk');
    final co = companionUpdateOps(
      _client,
      from('https://github.com/$kCompanionRepo/releases/download/v0.2.2/o.apk'),
      dir,
      inspect: (_) async => null,
      pinnedCert: 'aa',
      handOff: (_) async {},
    );
    expect(
      co.manual?.url,
      'https://github.com/$kCompanionRepo/releases/latest',
    );
    // Found on a mirror: GitHub's page may be exactly what is gone.
    expect(
      companionUpdateOps(_client, _rel(_sha), dir, inspect: (_) async => null, pinnedCert: 'aa', handOff: (_) async {}).manual?.url,
      'https://dl/o.apk',
    );
    expect(co.manual?.hint, contains('install it yourself'));
    for (final op in [
      githubInstallOps(
        FakeAdb(),
        _client,
        from('https://github.com/$kOpenDashRepo/releases/download/v0.2.2/o.apk'),
        dir,
        inspect: (_) async => null,
        makeHome: true,
      ),
      sendToScooterOps(
        FakeAdb(),
        _client,
        from('https://github.com/$kOpenDashRepo/releases/download/v0.2.2/o.apk'),
        dir,
        inspect: (_) async => null,
        manual: true,
      ),
    ]) {
      expect(
        op.manual?.url,
        'https://github.com/$kOpenDashRepo/releases/latest',
      );
      expect(op.manual?.canPickApk, isTrue);
      expect(op.manual?.hint, contains('Downloads'));
    }
  });

  test(
    'access fallback: refused is sealed, otherwise copy-key; a scooter that took the key is never sealed',
    () {
      expect(accessFallbackFor(null), AccessFallback.copyKey);
      expect(
        accessFallbackFor(ProvisionOutcome.unreachable),
        AccessFallback.copyKey,
      );
      expect(
        accessFallbackFor(ProvisionOutcome.unimplemented),
        AccessFallback.sealed,
      );
      expect(accessFallbackFor(ProvisionOutcome.failed), AccessFallback.sealed);
      expect(accessFallbackFor(ProvisionOutcome.ok), AccessFallback.copyKey);
    },
  );

  test('the launch sweep takes what an unfinished step left a day ago, nothing newer or not ours', () async {
    final temp = await Directory.systemTemp.createTemp('sweep-test');
    addTearDown(() => temp.delete(recursive: true));
    final now = DateTime.now().add(const Duration(days: 2));
    final oldApk = File('${temp.path}/downloads/o.apk')..createSync(recursive: true);
    final oldLink = Directory('${temp.path}/opendash-link-abc')..createSync();
    File('${oldLink.path}/link.apk').createSync();
    final oldInstall = Directory('${temp.path}/app-installxyz')..createSync();
    final other = Directory('${temp.path}/flutter_engine')..createSync();
    expect(await sweepStaleTemp(temp, now: now), 3);
    expect(oldApk.existsSync(), isFalse);
    expect(oldLink.existsSync(), isFalse);
    expect(oldInstall.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
    expect(Directory('${temp.path}/downloads').existsSync(), isTrue);

    final fresh = File('${temp.path}/downloads/n.apk')..createSync();
    expect(await sweepStaleTemp(temp), 0);
    expect(fresh.existsSync(), isTrue);
  });
}
