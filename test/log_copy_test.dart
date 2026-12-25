import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/report/report.dart';
import 'package:opendash_companion/scooter/ids.dart';

import 'fake_adb.dart';

const _tools = '/system/bin/gzip\n/system/bin/nice\n';

void main() {
  late Directory tmp;
  late AppLog log;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('logs');
    log = AppLog(File('${tmp.path}/companion.log'));
  });
  tearDown(() async => tmp.delete(recursive: true));

  FakeAdb scooter({String tools = _tools, Map<String, String> files = const {}}) => FakeAdb(answers: {'command -v gzip': tools})
    ..files.addAll({for (final e in files.entries) '$kOpenDashLogDir/${e.key}': e.value});

  Future<(LogBundle, Map<String, String>)> bundle(
    FakeAdb adb,
    List<ScooterLog> remote, {
    void Function(LogProgress)? onProgress,
    LogCancel? cancel,
    Duration quiet = kLogQuiet,
  }) async {
    final b = await buildLogBundle(log, Directory('${tmp.path}/reports'),
        adb: adb, remote: remote, summary: 'OpenDash: 1', onProgress: onProgress, cancel: cancel, quiet: quiet);
    final a = ZipDecoder().decodeBytes(b.zip.readAsBytesSync());
    return (b, {for (final e in a.files) e.name: String.fromCharCodes(e.content as List<int>)});
  }

  test('files come compressed where the scooter has gzip, asked once', () async {
    final adb = scooter(files: {'opendash.jsonl': 'a\n', 'opendash.1.jsonl': 'b\n'});
    await bundle(adb, const [ScooterLog('opendash.jsonl', 2), ScooterLog('opendash.1.jsonl', 2)]);
    expect(adb.log.where((c) => c.startsWith('command -v')), hasLength(1));
    expect(adb.log.where((c) => c.startsWith('gzip ')), hasLength(2));
    expect(adb.log.where((c) => c.startsWith('pull ')), isEmpty);
    expect(log.read(), contains('compressed'));
  });

  test('the line only reads: at the lowest priority, to its output', () {
    expect(gzipLine('/sdcard/a.jsonl', _tools), "nice -n 19 gzip -c '/sdcard/a.jsonl' 2>/dev/null");
    expect(gzipLine('/sdcard/a.jsonl', 'gzip'), "gzip -c '/sdcard/a.jsonl' 2>/dev/null");
    expect(gzipLine('/sdcard/a.jsonl', ''), isNull);
    expect(gzipLine("/sdcard/a'; reboot.jsonl", _tools), isNull);
  });

  test('without gzip they are copied as they are', () async {
    final adb = scooter(tools: '', files: {'opendash.jsonl': 'a\n'});
    final (b, _) = await bundle(adb, const [ScooterLog('opendash.jsonl', 2)]);
    expect(b.pulled, 1);
    expect(adb.log.where((c) => c.startsWith('gzip ')), isEmpty);
  });

  test('doubt about what came falls back to a plain copy of that file only', () async {
    final adb = scooter(files: {'opendash.jsonl': 'a\n', 'opendash.1.jsonl': 'b\n'});
    adb.onCopyLog = (path, _, gzip, _) async =>
        gzip != null && path.endsWith('opendash.jsonl') ? throw const LogCopyStopped(LogCopyEnd.badGzip, 'cut short') : null;
    final (b, z) = await bundle(adb, const [ScooterLog('opendash.jsonl', 2), ScooterLog('opendash.1.jsonl', 2)]);
    expect((b.pulled, b.failed), (2, 0));
    expect(z['opendash/opendash.jsonl'], 'a\n');
    expect(adb.log.where((c) => c.startsWith('pull ')), ['pull $kOpenDashLogDir/opendash.jsonl']);
  });

  test('a file that stalls is left out and named; the rest is kept', () async {
    final adb = scooter(files: {'opendash.jsonl': 'a\n', 'opendash.1.jsonl': 'b\n'});
    adb.onCopyLog = (path, _, _, _) async => path.endsWith('.1.jsonl') ? throw const LogCopyStopped(LogCopyEnd.stalled) : null;
    final (b, z) = await bundle(adb, const [ScooterLog('opendash.jsonl', 2), ScooterLog('opendash.1.jsonl', 2)]);
    expect((b.pulled, b.failed), (1, 1));
    expect(z.keys, isNot(contains('opendash/opendash.1.jsonl')));
    expect(z['summary.txt'], contains('missing: opendash/opendash.1.jsonl (2 B), the scooter stopped sending it'));
    expect(adb.log.where((c) => c.startsWith('pull ')), isEmpty, reason: 'half a minute more would be lost');
  });

  test('a scooter that is gone is not waited for once per file', () async {
    final adb = FakeAdb(onShell: (_) => throw const AdbFailure('Lost the connection to the scooter.'));
    final (b, z) = await bundle(adb, [for (var i = 1; i < 5; i++) ScooterLog('opendash.$i.jsonl', 2)]);
    expect(b.failed, 4);
    expect(adb.log.where((c) => c.startsWith('pull ')), hasLength(1));
    expect('missing:'.allMatches(z['summary.txt']!), hasLength(4));
  });

  test('silence is said on screen, and taken back when data comes', () async {
    final adb = scooter(files: {'opendash.jsonl': 'a\n'});
    adb.onCopyLog = (_, _, _, onBytes) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      onBytes!(1);
      return null;
    };
    final seen = <LogProgress>[];
    await bundle(adb, const [ScooterLog('opendash.jsonl', 2)], onProgress: seen.add, quiet: const Duration(milliseconds: 50));
    final said = seen.indexWhere((p) => p.waiting);
    expect(said, isNonNegative);
    expect(seen[said].label, contains('Waiting for the scooter…'));
    expect(seen.skip(said + 1).any((p) => p.waiting), isFalse);
  });

  test('cancel ends it, stops the copy, and keeps the connection', () async {
    final adb = scooter();
    final cancel = LogCancel();
    final copy = Completer<int?>();
    adb.onCopyLog = (_, _, _, _) {
      cancel.cancel();
      return copy.future;
    };
    final running = bundle(adb, const [ScooterLog('opendash.jsonl', 2)], cancel: cancel);
    unawaited(Future<void>.delayed(const Duration(milliseconds: 20), () => copy.completeError(const LogCopyStopped(LogCopyEnd.cancelled))));
    await expectLater(running, throwsA(isA<LogShareCancelled>()));
    expect(adb.logCancels, greaterThan(0));
    expect(adb.log, isNot(contains('disconnect')));
    expect(Directory('${tmp.path}/reports').listSync(), isEmpty);
  });

  test('a log written to while it was read ends on a whole line, and stays within 100%', () async {
    final adb = scooter(files: {'opendash.jsonl': '{"a":1}\n{"b":2}\n{"c"'});
    final seen = <LogProgress>[];
    final (_, z) = await bundle(adb, const [ScooterLog('opendash.jsonl', 8)], onProgress: seen.add);
    expect(z['opendash/opendash.jsonl'], '{"a":1}\n{"b":2}\n');
    expect(seen.where((p) => p.text == null).every((p) => p.done <= p.total), isTrue);
  });

  test('a rotated log that changed is said', () async {
    final adb = scooter(files: {'opendash.1.jsonl': 'a longer one\n'});
    final (_, z) = await bundle(adb, const [ScooterLog('opendash.1.jsonl', 2)]);
    expect(z['summary.txt'], contains('opendash/opendash.1.jsonl: replaced while it was read'));
  });

  test('the newest file is read before the ones it moves to', () {
    final l = newestFirst(const [
      ScooterLog('opendash.10.jsonl', 1),
      ScooterLog('opendash.2.jsonl', 1),
      ScooterLog('bus-1.jsonl', 1),
      ScooterLog('opendash.jsonl', 1),
      ScooterLog('opendash.1.jsonl', 1),
    ]);
    expect(l.map((e) => e.name), ['opendash.jsonl', 'opendash.1.jsonl', 'opendash.2.jsonl', 'opendash.10.jsonl', 'bus-1.jsonl']);
  });

  test('the text on screen', () {
    const mb = 1024 * 1024;
    expect(const LogProgress.copying(34 * mb, 77 * mb).label, 'Reading scooter logs, 34 of 77 MB, 44%');
    expect(const LogProgress.copying(mb, 4 * mb).label, 'Reading scooter logs, 1.0 of 4.0 MB, 25%');
    expect(const LogProgress.copying(512, 2048).label, 'Reading scooter logs, 1 of 2 KB, 25%');
    expect(const LogProgress.copying(0, 0).label, 'Reading scooter logs…');
  });

  test('durations and sizes go in the log, never a name of a file', () async {
    final adb = scooter(files: {'opendash.jsonl': 'a\n'});
    await bundle(adb, const [ScooterLog('opendash.jsonl', 2)]);
    final text = log.read();
    expect(text, contains(RegExp(r'log copy: openDash file 1 of 1: 2 B in \d+\.\d s, compressed')));
    expect(text, contains(RegExp(r'log zip: \d+ B in \d+\.\d s')));
    expect(text, isNot(contains('/sdcard')));
  });
}
