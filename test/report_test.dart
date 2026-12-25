import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/report/report.dart';
import 'package:opendash_companion/scooter/ids.dart';

import 'fake_adb.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('report'));
  tearDown(() async => tmp.delete(recursive: true));

  group('AppLog', () {
    test('appends timestamped lines and reads them back', () {
      final log = AppLog(File('${tmp.path}/a.log'), now: () => DateTime.utc(2026, 11, 25, 10));
      log.add('connect scooter: ok');
      log.add('second');
      expect(log.read(), '2026-11-25T10:00:00.000Z connect scooter: ok\n2026-11-25T10:00:00.000Z second\n');
    });

    test('no network address or MAC reaches the file, whoever wrote the line', () {
      final log = AppLog(File('${tmp.path}/a.log'), now: () => DateTime.utc(2026, 11, 25, 10, 30, 45));
      log.add('connect 192.0.2.7 via fe80::200:ff:fe00:1%wlan0 and fe80::1, device 02:00:00:aa:bb:cc, at 12:30:45');
      final text = log.read();
      expect(text, contains('connect <address> via <address> and <address>, device <mac>, at 12:30:45'));
      expect(text, startsWith('2026-11-25T10:30:45.000Z'), reason: 'the time stays a time');
    });

    test('keeps only the newest part when it grows past its cap', () {
      final log = AppLog(File('${tmp.path}/a.log'), maxBytes: 200);
      for (var i = 0; i < 50; i++) {
        log.add('line $i');
      }
      final text = log.read();
      expect(text.length, lessThanOrEqualTo(200));
      expect(text, contains('line 49'));
      expect(text, isNot(contains('line 0\n')));
      expect(text.split('\n').first, contains('line')); // starts on a whole line
    });

    test('a log that was never written reads empty', () {
      expect(AppLog(File('${tmp.path}/none.log')).read(), '');
    });
  });

  group('issueUrl', () {
    test('fills in versions only', () {
      final u = Uri.parse(issueUrl('abhijithvijayan/opendash', companion: 'v0.1.0 · build 42', openDash: '0.3.1', openDashBuild: 30100));
      expect(u.host, 'github.com');
      expect(u.path, '/abhijithvijayan/opendash/issues/new');
      expect(u.queryParameters['body'], 'OpenDash Companion: v0.1.0 · build 42\nOpenDash: 0.3.1 (build 30100)\n\nWhat happened:\n');
    });

    test('to the page the catalogue names, with the same details and which app it is about', () {
      const page = 'https://apps.example.org/report';
      final own = Uri.parse(issueUrl('abhijithvijayan/opendash-companion', companion: 'v0.5.5', openDash: '0.6.0', page: page));
      expect('${own.origin}${own.path}', page);
      expect(own.queryParameters['app'], 'companion');
      expect(own.queryParameters['body'], 'OpenDash Companion: v0.5.5\nOpenDash: 0.6.0\n\nWhat happened:\n');
      expect(Uri.parse(issueUrl('abhijithvijayan/opendash', companion: 'v0.5.5', page: page)).queryParameters['app'], 'opendash');
      expect(issuesHome('abhijithvijayan/opendash', null), 'https://github.com/abhijithvijayan/opendash/issues');
      expect(issuesHome('abhijithvijayan/opendash-companion', page), '$page?app=companion');
    });

    test('without OpenDash on the scooter', () {
      final body = Uri.parse(issueUrl('a/b', companion: 'Development build')).queryParameters['body']!;
      expect(body, 'OpenDash Companion: Development build\n\nWhat happened:\n');
    });
  });

  group('buildLogBundle', () {
    Map<String, String> unzip(File f) {
      final a = ZipDecoder().decodeBytes(f.readAsBytesSync());
      return {for (final e in a.files) e.name: String.fromCharCodes(e.content as List<int>)};
    }

    test("zips this app's log and OpenDash's own logs, not the bus recordings", () async {
      final log = AppLog(File('${tmp.path}/companion.log'))..add('hello');
      final adb = FakeAdb()
        ..files['$kOpenDashLogDir/opendash.jsonl'] = '{"e":1}'
        ..files['$kOpenDashLogDir/opendash.1.jsonl'] = '{"e":0}';
      final remote = [
        for (final n in ['opendash.jsonl', 'opendash.1.jsonl', 'bus-1.jsonl', 'raw-2.jsonl']) ScooterLog(n, 7),
      ];
      final b = await buildLogBundle(log, Directory('${tmp.path}/reports'), adb: adb, remote: remote, summary: 'OpenDash: 0.3.1');
      expect(b.pulled, 2);
      final z = unzip(b.zip);
      expect(z.keys, unorderedEquals(['companion.log', 'summary.txt', 'opendash/opendash.jsonl', 'opendash/opendash.1.jsonl']));
      expect(z['companion.log'], contains('hello'));
      expect(z['summary.txt'], 'OpenDash: 0.3.1\n');
      expect(adb.log.where((c) => c.startsWith('pull')), hasLength(2));
    });

    test('still shares this app\'s log when the scooter has none, or a pull fails', () async {
      final log = AppLog(File('${tmp.path}/companion.log'))..add('hello');
      final adb = FakeAdb(); // listed but the pull fails
      final b = await buildLogBundle(log, Directory('${tmp.path}/reports'), adb: adb, remote: const [ScooterLog('opendash.jsonl', 10)]);
      expect(b.pulled, 0);
      expect(b.failed, 1);
      expect(unzip(b.zip).keys, ['companion.log']);
    });

    test("the scooter's crash records go in a file of their own", () async {
      final log = AppLog(File('${tmp.path}/companion.log'))..add('hello');
      final adb = FakeAdb(answers: {
        "date '+%Y": '2026-11-28 14:00:00\n#### opendash-companion tag system_server_crash\n'
            '========================================\n2026-11-28 13:45:20 system_server_crash (text, 9 bytes)\nOOM in pm\n',
      });
      final b = await buildLogBundle(log, Directory('${tmp.path}/reports'),
          adb: adb, kinds: const {LogKind.companion, LogKind.scooterCrashes}, summary: 'OpenDash: 0.3.9');
      final z = unzip(b.zip);
      expect(z.keys, unorderedEquals(['companion.log', 'summary.txt', 'scooter/system-crashes.txt']));
      expect(z['scooter/system-crashes.txt'], contains('OOM in pm'));
      expect(z['summary.txt'], 'OpenDash: 0.3.9\nscooter crash records: 1 entries\n');
    });

    test('crash records that cannot be read never fail the share', () async {
      final log = AppLog(File('${tmp.path}/companion.log'))..add('hello');
      final adb = FakeAdb(onShell: (cmd) => throw const AdbFailure('Lost the connection to the scooter.'));
      final b = await buildLogBundle(log, Directory('${tmp.path}/reports'),
          adb: adb, kinds: const {LogKind.companion, LogKind.scooterCrashes}, summary: 'OpenDash: 0.3.9');
      final z = unzip(b.zip);
      expect(z.keys, unorderedEquals(['companion.log', 'summary.txt']));
      expect(z['summary.txt'], contains('scooter crash records: could not be read'));
    });

    test("this app's log can be left out", () async {
      final adb = FakeAdb()..files['$kOpenDashLogDir/opendash.jsonl'] = 'x';
      final b = await buildLogBundle(
        AppLog(File('${tmp.path}/c.log')),
        Directory('${tmp.path}/reports'),
        adb: adb,
        remote: const [ScooterLog('opendash.jsonl', 1)],
        kinds: {LogKind.openDash},
      );
      expect(unzipNames(b.zip), ['opendash/opendash.jsonl']);
    });

    test('without a scooter', () async {
      final b = await buildLogBundle(AppLog(File('${tmp.path}/companion.log')), Directory('${tmp.path}/reports'));
      expect(unzip(b.zip).keys, ['companion.log']);
    });

    test('an earlier bundle is cleared away', () async {
      final dir = Directory('${tmp.path}/reports');
      final log = AppLog(File('${tmp.path}/companion.log'));
      final first = await buildLogBundle(log, dir);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final second = await buildLogBundle(log, dir);
      expect(first.zip.existsSync(), isFalse);
      expect(second.zip.existsSync(), isTrue);
    });
  });

  group("the scooter's crash records", () {
    String entry(String at, String tag, String body) => '========================================\n$at $tag (text, ${body.length} bytes)\n$body\n';
    String dump(String now, Map<String, String> perTag) => [
      now,
      for (final t in kCrashTags) '#### opendash-companion tag $t\n${perTag[t] ?? 'Drop box contents: 0 entries\nSearching for: $t\n'}\n',
    ].join('\n');

    test('keep the last 24 hours by the scooter\'s clock, each kind under its name', () {
      final r = crashRecords(dump('2026-11-28 14:00:00', {
        'system_server_crash': 'Drop box contents: 3 entries\nSearching for: system_server_crash\n\n'
            '${entry('2026-11-20 09:00:00', 'system_server_crash', 'old crash')}'
            '${entry('2026-11-28 13:45:20', 'system_server_crash', 'java.lang.OutOfMemoryError\n\tat com.android.server.pm.PackageManagerService.installPackage')}',
        'SYSTEM_BOOT': entry('2026-11-28 13:46:50', 'SYSTEM_BOOT', 'Build: ola/s1/s1:10/QKQ1/1:user/test-keys'),
      }));
      expect(r.entries, 2);
      expect(r.text, contains('== system_server_crash\n\n2026-11-28 13:45:20 system_server_crash (text,'));
      expect(r.text, contains('PackageManagerService.installPackage'));
      expect(r.text, contains('== SYSTEM_BOOT'));
      expect(r.text, isNot(contains('old crash')));
      expect(r.text, isNot(contains('Drop box contents')));
      expect(r.text, isNot(contains('====')));
    });

    test('a kind with nothing in the last day keeps its newest entry: the clock is wrong during a restart', () {
      final r = crashRecords(dump('2026-11-28 14:00:00', {
        'SYSTEM_RESTART': '${entry('2023-05-01 00:00:10', 'SYSTEM_RESTART', 'first')}${entry('2023-05-01 00:00:40', 'SYSTEM_RESTART', 'second')}',
      }));
      expect(r.entries, 1);
      expect(r.text, contains('second'));
      expect(r.text, isNot(contains('first')));
    });

    test('the tail of an entry cut by the size cap is left out', () {
      final r = crashRecords(dump('2026-11-28 14:00:00', {
        'SYSTEM_LAST_KMSG': 'half a kernel line with no header\n${entry('2026-11-28 13:46:00', 'SYSTEM_LAST_KMSG', '[ 0.000000] Booting Linux')}',
      }));
      expect(r.text, isNot(contains('half a kernel line')));
      expect(r.text, contains('Booting Linux'));
    });

    test('mask what names the scooter or the network', () {
      final r = crashRecords(dump('2026-11-28 14:00:00', {
        'SYSTEM_LAST_KMSG': entry(
          '2026-11-28 13:46:00',
          'SYSTEM_LAST_KMSG',
          'Kernel command line: androidboot.serialno=4d2a9f01 androidboot.wifimacaddr=b4:ed:d5:25:2a:61\n'
              'wlan0: 192.168.43.17 fe80::b6ed:d5ff:fe25:2a61 vin P52WXXXXXPA012345 ok',
        ),
      }));
      expect(r.text, contains('androidboot.serialno=<serial>'));
      expect(r.text, contains('<mac>'));
      for (final secret in ['4d2a9f01', 'b4:ed:d5:25:2a:61', '192.168.43.17', 'fe80::b6ed', 'P52WXXXXXPA012345']) {
        expect(r.text, isNot(contains(secret)));
      }
    });

    test('nothing recorded is nothing to share', () {
      expect(crashRecords(dump('2026-11-28 14:00:00', {})).entries, 0);
      expect(crashRecords('').text, '');
    });

    test('are asked for in one line, per kind and capped on the scooter', () async {
      final adb = FakeAdb();
      await readCrashRecords(adb);
      expect(adb.log.single, contains('dumpsys dropbox --print \$t 2>/dev/null | tail -c 49152'));
      for (final t in kCrashTags) {
        expect(adb.log.single, contains(t));
      }
    });
  });

  group('scooter logs', () {
    const listing = '''total 72
-rw-rw---- 1 10224 1078   576 2026-11-25 17:32 burst-20261125T120245-10325-command_failed.jsonl
-rw-rw---- 1 10224 1078 38211 2026-11-25 17:33 bus-20261125T120235-273.jsonl
-rw-rw---- 1 10224 1078 22271 2026-11-25 17:33 opendash.jsonl
-rw-rw---- 1 10224 1078 90000 2026-11-25 17:30 opendash.1.jsonl
-rw-rw---- 1 10224 1078 5000000 2026-11-25 17:30 raw-1.jsonl
-rw-rw---- 1 10224 1078    10 2026-11-25 17:30 notes.txt
drwxrws--- 2 10224 1078  4096 2026-11-25 17:30 old
''';

    test('parses ls -ln into files of each kind, ignoring the rest', () {
      final logs = parseScooterLogs(listing);
      expect(logs.map((l) => l.name), [
        'burst-20261125T120245-10325-command_failed.jsonl',
        'bus-20261125T120235-273.jsonl',
        'opendash.jsonl',
        'opendash.1.jsonl',
        'raw-1.jsonl',
      ]);
      expect(logs.firstWhere((l) => l.name == 'opendash.jsonl').bytes, 22271);
      expect(logs.where((l) => l.kind == LogKind.openDash), hasLength(2));
      expect(logs.where((l) => l.kind == LogKind.canBus), hasLength(3));
    });

    test('an empty or missing folder lists nothing', () {
      expect(parseScooterLogs(''), isEmpty);
      expect(parseScooterLogs('ls: /sdcard/x: No such file or directory'), isEmpty);
    });

    test('sizes read for people', () {
      expect(formatBytes(512), '512 B');
      expect(formatBytes(22271), '22 KB');
      expect(formatBytes(5000000), '4.8 MB');
      expect(formatBytes(0), '0 B');
    });

    test('only the chosen kinds are pulled', () async {
      final log = AppLog(File('${tmp.path}/companion.log'))..add('hello');
      final remote = parseScooterLogs(listing);
      final adb = FakeAdb();
      for (final l in remote) {
        adb.files['$kOpenDashLogDir/${l.name}'] = l.name;
      }
      final b = await buildLogBundle(log, Directory('${tmp.path}/reports'), adb: adb, remote: remote, kinds: {LogKind.canBus});
      expect(
        unzipNames(b.zip),
        unorderedEquals(['can/burst-20261125T120245-10325-command_failed.jsonl', 'can/bus-20261125T120235-273.jsonl', 'can/raw-1.jsonl']),
      );
      expect(b.pulled, 3);
    });

    test('progress goes from nothing to all of the listed bytes, then to the zip', () async {
      final remote = parseScooterLogs(listing);
      final adb = FakeAdb();
      for (final l in remote) {
        adb.files['$kOpenDashLogDir/${l.name}'] = 'x' * l.bytes;
      }
      final seen = <LogProgress>[];
      await buildLogBundle(
        AppLog(File('${tmp.path}/c.log')),
        Directory('${tmp.path}/reports'),
        adb: adb,
        remote: remote,
        kinds: LogKind.values.toSet(),
        onProgress: seen.add,
      );
      final copying = seen.where((p) => p.text == null).toList();
      final all = remote.fold(0, (a, l) => a + l.bytes);
      expect(copying.map((p) => p.total).toSet(), {all});
      expect(copying.first.done, 0);
      expect(copying.last.done, all);
      expect(copying.map((p) => p.done), orderedEquals([...copying.map((p) => p.done)]..sort()));
      expect(copying.last.label, endsWith('100%'));
      expect(seen.last.label, 'Making the zip…');
    });

    test("OpenAuto's and OpenPlay's logs are listed from their own folders and zipped under their names", () async {
      final adb = FakeAdb(answers: {
        'ls -ln ${projectionLogDir('openauto')}': '-rw-rw---- 1 1 1 900 2026-12-24 17:33 openauto.jsonl\n'
            '-rw-rw---- 1 1 1 524288 2026-12-24 17:00 openauto.1.jsonl\n'
            '-rw-rw---- 1 1 1 10 2026-12-24 17:00 other.txt\n',
        'ls -ln ${projectionLogDir('openplay')}': 'ls: /sdcard/Android/data/in.abhijithvijayan.opendash.play/files/logs: No such file or directory',
      })
        ..files['${projectionLogDir('openauto')}/openauto.jsonl'] = '{"evt":"session"}'
        ..files['${projectionLogDir('openauto')}/openauto.1.jsonl'] = '{"evt":"app/start"}';
      final remote = await listProjectionLogs(adb);
      expect(remote.map((l) => l.name), ['openauto.jsonl', 'openauto.1.jsonl']);
      expect(remote.every((l) => l.kind == LogKind.projection), isTrue);
      expect(remote.first.bytes, 900);
      expect(projectionLogDir('openplay'), '/sdcard/Android/data/in.abhijithvijayan.opendash.play/files/logs');

      final log = AppLog(File('${tmp.path}/companion.log'))..add('hello');
      final b = await buildLogBundle(log, Directory('${tmp.path}/reports'),
          adb: adb, remote: [...parseScooterLogs(listing), ...remote], kinds: {LogKind.projection});
      expect(unzipNames(b.zip), unorderedEquals(['openauto/openauto.jsonl', 'openauto/openauto.1.jsonl']));
      expect(adb.log, contains('pull ${projectionLogDir('openauto')}/openauto.jsonl'));
    });

    test("a projection app's listing names only its own log files", () {
      final l = parseScooterLogs('-rw-rw---- 1 1 1 9 2026-12-24 17:33 openplay.jsonl\n'
          '-rw-rw---- 1 1 1 9 2026-12-24 17:33 openauto.jsonl\n'
          '-rw-rw---- 1 1 1 9 2026-12-24 17:33 opendash.jsonl\n', app: 'openplay');
      expect(l.map((e) => e.name), ['openplay.jsonl']);
      expect(l.single.folder, 'openplay');
      expect(ScooterLog('openplay.jsonl', 1, app: 'elsewhere').kind, isNull);
    });

    test('listing the projection apps never fails the share', () async {
      final adb = FakeAdb(onShell: (cmd) => throw const AdbFailure('Lost the connection to the scooter.'));
      expect(await listProjectionLogs(adb), isEmpty);
    });

    group('clearing', () {
      const pid = 'pidof $kOpenDashPackage';
      const stop = 'am force-stop $kOpenDashPackage';
      const direct = 'am start -S -W -n $kOpenDashActivity';
      const home = 'am start -a android.intent.action.MAIN -c android.intent.category.HOME';
      int at(FakeAdb adb, String prefix) => adb.log.indexWhere((c) => c.startsWith(prefix));

      test('a running OpenDash is stopped, only listed files are removed, and it is started again', () async {
        final adb = FakeAdb(answers: {'ls -ln $kOpenDashLogDir': listing, pid: '4242\n'});
        final done = await clearScooterLogs(adb, viaHome: false);
        expect(done, (deleted: 4, restarted: true));
        expect(at(adb, stop), greaterThanOrEqualTo(0));
        expect(at(adb, 'rm -f '), greaterThan(at(adb, stop)));
        expect(at(adb, direct), greaterThan(at(adb, 'rm -f ')));
        final rm = adb.log[at(adb, 'rm -f ')];
        expect(rm, contains('opendash.1.jsonl'));
        expect(rm, contains('bus-20261125T120235-273.jsonl'));
        expect(rm, isNot(contains('notes.txt')));
      });

      test("the rider's raw recordings are kept unless asked for", () async {
        final kept = FakeAdb(answers: {'ls -ln $kOpenDashLogDir': listing});
        expect((await clearScooterLogs(kept, viaHome: false)).deleted, 4);
        expect(kept.log[at(kept, 'rm -f ')], isNot(contains('raw-1.jsonl')));

        final gone = FakeAdb(answers: {'ls -ln $kOpenDashLogDir': listing});
        expect((await clearScooterLogs(gone, viaHome: false, raw: true)).deleted, 5);
        expect(gone.log[at(gone, 'rm -f ')], contains('$kOpenDashLogDir/raw-1.jsonl'));
      });

      test('an OpenDash that is not running is neither stopped nor started', () async {
        for (final viaHome in [false, true]) {
          final adb = FakeAdb(answers: {'ls -ln $kOpenDashLogDir': listing});
          final done = await clearScooterLogs(adb, viaHome: viaHome);
          expect(done, (deleted: 4, restarted: false));
          expect(adb.log.where((c) => c.startsWith('am ') || c.startsWith('input ')), isEmpty);
          expect(at(adb, 'rm -f '), greaterThanOrEqualTo(0));
        }
      });

      test('a scooter that cannot say whether OpenDash runs counts as not running', () async {
        final adb = FakeAdb(answers: {'ls -ln $kOpenDashLogDir': listing, pid: '/system/bin/sh: pidof: not found'});
        expect((await clearScooterLogs(adb, viaHome: false)).restarted, isFalse);
        expect(adb.log.where((c) => c.startsWith('am ')), isEmpty);
      });

      test('an OpenDash that is the home screen comes back through the home screen', () async {
        final adb = FakeAdb(answers: {'ls -ln $kOpenDashLogDir': listing, pid: '4242'});
        await clearScooterLogs(adb, viaHome: true);
        expect(at(adb, home), greaterThan(at(adb, 'rm -f ')));
        expect(at(adb, direct), -1);
      });

      test('a removal that fails still starts OpenDash again, and is the error reported', () async {
        final adb = FakeAdb(
          answers: {'ls -ln $kOpenDashLogDir': listing, pid: '4242', 'am start': 'Error: no'},
          onShell: (cmd) => cmd.startsWith('rm -f ') ? ShellReply(output: 'rm: Read-only file system', exitCode: 1) : null,
        );
        await expectLater(
          clearScooterLogs(adb, viaHome: false),
          throwsA(isA<AdbFailure>().having((e) => e.message, 'message', 'Could not remove OpenDash log files.')),
        );
        expect(at(adb, direct), greaterThan(at(adb, 'rm -f ')));
      });

      test('a lost link while removing still tries to start OpenDash again', () async {
        final adb = FakeAdb(
          answers: {pid: '4242'},
          onShell: (cmd) => cmd.startsWith('ls -ln') ? throw const AdbFailure('Lost the connection to the scooter.') : null,
        );
        await expectLater(
          clearScooterLogs(adb, viaHome: false),
          throwsA(isA<AdbFailure>().having((e) => e.message, 'message', 'Lost the connection to the scooter.')),
        );
        expect(at(adb, direct), greaterThanOrEqualTo(0));
      });

      test('a restart that fails is said, after the logs are gone', () async {
        final adb = FakeAdb(answers: {'ls -ln $kOpenDashLogDir': listing, pid: '4242', 'am start': 'Error: Activity class does not exist.'});
        await expectLater(
          clearScooterLogs(adb, viaHome: false),
          throwsA(isA<AdbFailure>().having((e) => e.message, 'message', contains('could not be restarted'))),
        );
        expect(at(adb, 'rm -f '), greaterThanOrEqualTo(0));
      });

      test('nothing is removed when OpenDash cannot be stopped', () async {
        final adb = FakeAdb(
          answers: {'ls -ln $kOpenDashLogDir': listing, pid: '4242'},
          onShell: (cmd) => cmd == stop ? ShellReply(output: '', exitCode: 1) : null,
        );
        await expectLater(clearScooterLogs(adb, viaHome: false), throwsA(isA<AdbFailure>()));
        expect(at(adb, 'rm -f '), -1);
      });
    });
  });
}

List<String> unzipNames(File f) => ZipDecoder().decodeBytes(f.readAsBytesSync()).files.map((e) => e.name).toList();
