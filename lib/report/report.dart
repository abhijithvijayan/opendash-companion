import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:archive/archive_io.dart';

import '../adb/adb.dart';
import '../scooter/ids.dart';
import '../scooter/operations.dart';
import 'app_log.dart';

/// A new issue on [repo] with the versions filled in. Nothing that identifies
/// the rider, the phone or the scooter; the rider writes the rest.
///
/// [page]: where reports go when the catalogue names a place
/// (`links.issues`): the same details as its `?body=`, and which app they
/// are about. Null is GitHub's own new-issue form.
String issueUrl(String repo, {required String companion, String? openDash, int? openDashBuild, String? page}) {
  final lines = [
    'OpenDash Companion: $companion',
    if (openDash != null) 'OpenDash: $openDash${openDashBuild == null ? '' : ' (build $openDashBuild)'}',
  ];
  final body = Uri.encodeComponent('${lines.join('\n')}\n\nWhat happened:\n');
  if (page != null) return '${issuesHome(repo, page)}&body=$body';
  return 'https://github.com/$repo/issues/new?body=$body';
}

/// Where problems with the app of [repo] are reported: [page] when the
/// catalogue names one, else the repository's issues.
String issuesHome(String repo, String? page) => page == null
    ? 'https://github.com/$repo/issues'
    : '$page${page.contains('?') ? '&' : '?'}app=${repo == kCompanionRepo ? 'companion' : 'opendash'}';

enum LogKind {
  /// This app's own log: connections and every step it ran.
  companion,

  /// OpenDash's own log and its rotations. Masked before it's written.
  openDash,

  /// The CAN bus recordings in the same folder: changed frames, event bursts
  /// and raw captures. Large; needed for a wrong reading or a fault.
  canBus,

  /// Android's own record of system crashes and restarts on the scooter
  /// ([readCrashRecords]). Not a file in OpenDash's folder.
  scooterCrashes,

  /// The event logs of OpenAuto and OpenPlay, each in its own app's folder
  /// ([kProjectionLogApps]): connections, sessions and the link to OpenDash.
  projection,
}

/// OpenDash's projection apps by the folder their log goes under in the zip.
/// Each keeps a small event log (`AppEventLog.kt` in its repo), at most two
/// files, `<name>.jsonl` and `<name>.1.jsonl`, with no phone or network names
/// or addresses in it, in its own folder on the scooter's shared storage.
const kProjectionLogApps = {
  'openauto': 'in.abhijithvijayan.opendash.auto',
  'openplay': 'in.abhijithvijayan.opendash.play',
};

String projectionLogDir(String app) => '/sdcard/Android/data/${kProjectionLogApps[app]}/files/logs';

/// A log file on the scooter: in OpenDash's folder, or with [app] in that
/// projection app's ([kProjectionLogApps]).
class ScooterLog {
  const ScooterLog(this.name, this.bytes, {this.app});
  final String name;
  final int bytes;
  final String? app;

  LogKind? get kind => app != null
      ? (kProjectionLogApps.containsKey(app) && RegExp('^$app(\\.1)?\\.jsonl\$').hasMatch(name) ? LogKind.projection : null)
      : _openDashLog.hasMatch(name)
      ? LogKind.openDash
      : _canLog.hasMatch(name)
      ? LogKind.canBus
      : null;

  String get remotePath => '${app == null ? kOpenDashLogDir : projectionLogDir(app!)}/$name';

  /// Its folder in the zip.
  String get folder => app ?? (kind == LogKind.canBus ? 'can' : 'opendash');

  /// A capture the rider started by hand, unlike the rest, which OpenDash
  /// writes by itself.
  bool get isRaw => name.startsWith('raw-');
}

final _openDashLog = RegExp(r'^opendash(\.\d+)?\.jsonl$');
final _canLog = RegExp(r'^(bus|burst|raw)-[\w.-]+\.jsonl$');

/// `ls -ln` of OpenDash's log folder (or of [app]'s), as the files this app
/// knows how to send.
List<ScooterLog> parseScooterLogs(String ls, {String? app}) => [
  for (final line in ls.split('\n'))
    if (line.startsWith('-'))
      if (line.trim().split(RegExp(r'\s+')) case final f when f.length >= 8)
        if (ScooterLog(f.last, int.tryParse(f[4]) ?? 0, app: app) case final l when l.kind != null) l,
];

/// Lists OpenDash's logs on the scooter without pulling anything.
Future<List<ScooterLog>> listScooterLogs(Adb adb) async => parseScooterLogs((await adb.shell('ls -ln $kOpenDashLogDir')).output);

/// Lists OpenAuto's and OpenPlay's logs. An app that isn't installed has no
/// folder and lists nothing; never throws, as these are extra evidence.
Future<List<ScooterLog>> listProjectionLogs(Adb adb) async => [
  for (final app in kProjectionLogApps.keys)
    ...await adb.shell('ls -ln ${projectionLogDir(app)}').then((r) => parseScooterLogs(r.output, app: app), onError: (_) => const <ScooterLog>[]),
];

/// Removes OpenDash's event logs and CAN recordings, and the rider's raw
/// recordings only when [raw]. A running OpenDash is stopped first, so open
/// file handles cannot keep writing into deleted files, and started again
/// after, also when the removal failed. One that was not running is left
/// alone: the rider may be on the stock dashboard.
/// Only names accepted by [parseScooterLogs] are ever passed to `rm`.
Future<({int deleted, bool restarted})> clearScooterLogs(Adb adb, {required bool viaHome, bool raw = false}) async {
  final running = RegExp(r'^\d+( \d+)*$').hasMatch((await adb.shell('pidof $kOpenDashPackage')).output.trim());
  if (running) {
    final stop = await adb.shell('am force-stop $kOpenDashPackage');
    if (stop.exitCode != 0) throw const AdbFailure('Could not stop OpenDash before clearing its logs.');
  }

  Object? clearError;
  var deleted = 0;
  try {
    final logs = [
      for (final l in await listScooterLogs(adb))
        if (raw || !l.isRaw) l,
    ];
    if (logs.isNotEmpty) {
      final paths = logs.map((l) => '$kOpenDashLogDir/${l.name}').join(' ');
      final removed = await adb.shell('rm -f $paths');
      if (removed.exitCode != 0) throw const AdbFailure('Could not remove OpenDash log files.');
      deleted = logs.length;
    }
  } catch (e) {
    clearError = e;
  }

  if (running) {
    final launch = launchOps(adb, viaHome: viaHome);
    await launch.run().drain<void>();
    if (clearError == null && launch.failed) {
      throw const AdbFailure('The logs were cleared, but OpenDash could not be restarted.');
    }
  }
  if (clearError != null) throw clearError;
  return (deleted: deleted, restarted: running);
}

/// The entries of Android's dropbox that say why the scooter's system
/// process died or the scooter restarted. Unlike logcat they are still there
/// after the restart.
const kCrashTags = [
  'system_server_crash',
  'system_server_watchdog',
  'system_server_anr',
  'SYSTEM_BOOT',
  'SYSTEM_RESTART',
  'SYSTEM_LAST_KMSG',
  'SYSTEM_TOMBSTONE',
];

/// The newest part of each tag is kept, so all seven stay under 350 KB.
const _crashBytesPerTag = 48 * 1024;
const _crashTagMark = '#### opendash-companion tag';
final _crashEntry = RegExp(r'^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) (\S+) \(.*\)\s*$', multiLine: true);

final _crashCommand =
    "date '+%Y-%m-%d %H:%M:%S'; "
    'for t in ${kCrashTags.join(' ')}; do '
    "echo '$_crashTagMark' \$t; "
    'dumpsys dropbox --print \$t 2>/dev/null | tail -c $_crashBytesPerTag; '
    'echo; done';

final _serial = RegExp(r'(serialno|serial_number|ro\.serialno|ro\.boot\.serialno|Serial)(\s*[=:]\s*)[^\s,\]]+', caseSensitive: false);
final _vin = RegExp(r'\b(?=[A-HJ-NPR-Z0-9]*[A-HJ-NPR-Z])(?=[A-HJ-NPR-Z0-9]*\d)[A-HJ-NPR-Z0-9]{17}\b');

/// Dropbox text is Android's, not OpenDash's, so nothing has masked it: a
/// kernel log names the scooter's serial number and its network addresses.
String maskScooterIds(String text) => maskAddresses(
  text.replaceAllMapped(_serial, (m) => '${m[1]}${m[2]}<serial>').replaceAll(_vin, '<vin>'),
);

/// What [_crashCommand] printed, as the text to share: per tag, the entries
/// from the 24 hours before the scooter's own clock. Its clock starts at the
/// firmware's build date after a restart until the network sets it, so an
/// entry written during that restart can look years old: when a tag has
/// nothing in the last day, its newest entry is kept instead. Empty when
/// there are no entries at all.
({String text, int entries}) crashRecords(String out) {
  final firstBreak = out.indexOf('\n');
  final now = DateTime.tryParse((firstBreak < 0 ? out : out.substring(0, firstBreak)).trim());
  final sections = <String>[];
  var kept = 0;
  for (final chunk in out.split(_crashTagMark).skip(1)) {
    final lineEnd = chunk.indexOf('\n');
    if (lineEnd < 0) continue;
    final tag = chunk.substring(0, lineEnd).trim();
    final body = chunk.substring(lineEnd + 1);
    // The cut at the size cap can leave the tail of an entry first: only
    // text under a header line of this tag is an entry.
    final heads = [
      for (final m in _crashEntry.allMatches(body))
        if (m[2] == tag) m,
    ];
    final entries = [
      for (final (i, m) in heads.indexed)
        (
          at: DateTime.tryParse(m[1]!),
          text: body.substring(m.start, i + 1 < heads.length ? heads[i + 1].start : body.length).replaceAll(RegExp(r'\n=+\s*$'), '').trimRight(),
        ),
    ];
    if (entries.isEmpty) continue;
    var recent = [
      for (final e in entries)
        if (now != null && e.at != null && now.difference(e.at!) <= const Duration(hours: 24)) e,
    ];
    if (recent.isEmpty) recent = [entries.last];
    kept += recent.length;
    sections.add(['== $tag', for (final e in recent) e.text].join('\n\n'));
  }
  if (sections.isEmpty) return (text: '', entries: 0);
  final head =
      "Android's record of system crashes and restarts on the scooter (dropbox).\n"
      "The last 24 hours by the scooter's clock${now == null ? '' : ' ($now)'}, or the newest entry of a kind when it has none.\n"
      'Network addresses, serial numbers and the VIN are masked.';
  return (text: maskScooterIds('$head\n\n${sections.join('\n\n')}\n'), entries: kept);
}

/// Null when the scooter couldn't be asked. Never throws: this is extra
/// evidence, and a share goes on without it.
Future<({String text, int entries})?> readCrashRecords(Adb adb, {Duration timeout = const Duration(seconds: 30)}) async {
  try {
    return crashRecords((await adb.shell(_crashCommand).timeout(timeout)).output);
  } catch (_) {
    return null;
  }
}

String formatBytes(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).round()} KB';
  return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// What sharing the logs is doing now.
class LogProgress {
  const LogProgress.copying(this.done, this.total, {this.waiting = false}) : text = null;
  const LogProgress.step(String this.text) : done = 0, total = 0, waiting = false;

  final int done;
  final int total;

  /// Nothing has come from the scooter for [kLogQuiet].
  final bool waiting;
  final String? text;

  /// "Reading scooter logs, 34 of 77 MB, 44%", from the sizes the scooter
  /// listed.
  String get label {
    if (text != null) return text!;
    if (total <= 0) return 'Reading scooter logs…';
    const mb = 1024 * 1024;
    final (unit, name) = total < mb ? (1024, 'KB') : (mb, 'MB');
    String n(int b) => (b / unit).toStringAsFixed(name == 'MB' && total < 10 * mb ? 1 : 0);
    return 'Reading scooter logs, ${n(done)} of ${n(total)} $name, ${done * 100 ~/ total}%'
        '${waiting ? '\nWaiting for the scooter…' : ''}';
  }
}

/// No data for this long is said on screen; after [LogCopyEnd.stalled] the
/// file is given up on.
const kLogQuiet = Duration(seconds: 5);

/// Thrown by [buildLogBundle] when the rider cancelled.
class LogShareCancelled implements Exception {
  const LogShareCancelled();
}

/// The rider's Cancel, for [buildLogBundle].
class LogCancel {
  final _asked = Completer<void>();
  bool get asked => _asked.isCompleted;

  void cancel() {
    if (!asked) _asked.complete();
  }

  void check() {
    if (asked) throw const LogShareCancelled();
  }

  /// [work], given up on at once when cancelled.
  Future<T> over<T>(Future<T> work) => Future.any([work, _asked.future.then<T>((_) => throw const LogShareCancelled())]);
}

class LogBundle {
  const LogBundle(this.zip, {this.pulled = 0, this.failed = 0});
  final File zip;

  /// Scooter files that made it in, and ones that couldn't be read.
  final int pulled;
  final int failed;
}

/// [logs] with each log before its own rotations, newest first. When OpenDash
/// starts a new file halfway, what was copied moves to the next name and
/// comes twice; the other way round a file would be missing.
List<ScooterLog> newestFirst(List<ScooterLog> logs) {
  final rotated = RegExp(r'\.(\d+)\.jsonl$');
  final groups = <String, List<(int, ScooterLog)>>{};
  for (final l in logs) {
    final m = rotated.firstMatch(l.name);
    final base = '${l.folder}/${m == null ? l.name : l.name.replaceFirst(rotated, '.jsonl')}';
    (groups[base] ??= []).add((m == null ? 0 : int.parse(m[1]!), l));
  }
  return [
    for (final g in groups.values) ...[for (final e in g..sort((a, b) => a.$1.compareTo(b.$1))) e.$2],
  ];
}

/// The line that writes [path] to its output as gzip, by [tools] (what
/// `command -v gzip nice` answered); null when it can't be. At the lowest
/// priority where there is `nice`: the dashboard draws on the same processor.
String? gzipLine(String path, String tools) {
  bool has(String t) => tools.split('\n').any((l) => l.trim() == t || l.trim().endsWith('/$t'));
  if (!has('gzip') || !RegExp(r'^[\w./-]+$').hasMatch(path)) return null;
  return "${has('nice') ? 'nice -n 19 ' : ''}gzip -c '$path' 2>/dev/null";
}

/// Copies one log, compressed when [tools] can and as it is when what came
/// was in any doubt. The size on the phone.
Future<({int bytes, bool gzip})> _copyLog(
  Adb adb,
  ScooterLog l,
  String to,
  String tools,
  AppLog log,
  LogCancel cancel,
  void Function(int bytes) onBytes,
) async {
  final gzip = gzipLine(l.remotePath, tools);
  if (gzip != null) {
    try {
      return (bytes: await adb.copyLog(l.remotePath, to, gzip: gzip, onBytes: onBytes), gzip: true);
    } on LogCopyStopped catch (e) {
      if (e.why != LogCopyEnd.badGzip) rethrow;
      log.add('log copy: compressed ${l.kind?.name} file refused (${e.detail}); copying it as it is');
    }
    cancel.check();
    onBytes(0);
  }
  return (bytes: await adb.copyLog(l.remotePath, to, onBytes: onBytes), gzip: false);
}

/// Cuts a line the scooter was still writing off the end of [f].
Future<void> _dropHalfLine(File f) async {
  final file = await f.open(mode: FileMode.append);
  try {
    final size = await file.length();
    final from = max(0, size - 1024 * 1024);
    await file.setPosition(from);
    final end = (await file.read(size - from)).lastIndexOf(10);
    if (end >= 0) await file.truncate(from + end + 1);
  } finally {
    await file.close();
  }
}

/// Zips the chosen [kinds] into [dir] (cleared first, so only the newest
/// bundle is kept): this app's log, and from [remote] (the scooter's listing)
/// the files of the chosen kinds, copied over [adb]. A file that can't be
/// copied is left out, counted in [LogBundle.failed] and named in
/// [summary]'s file. The scooter's crash records go in a file of their own,
/// and can't fail the bundle.
Future<LogBundle> buildLogBundle(
  AppLog log,
  Directory dir, {
  Adb? adb,
  List<ScooterLog> remote = const [],
  Set<LogKind> kinds = const {LogKind.companion, LogKind.openDash},
  String? summary,
  void Function(LogProgress)? onProgress,
  LogCancel? cancel,
  Duration quiet = kLogQuiet,
}) async {
  final stop = cancel ?? LogCancel();
  if (dir.existsSync()) await dir.delete(recursive: true);
  final work = await Directory('${dir.path}/work').create(recursive: true);
  try {
    final notes = <String>[];
    final wanted = adb == null ? const <ScooterLog>[] : newestFirst([for (final l in remote) if (kinds.contains(l.kind)) l]);
    var pulled = 0, failed = 0;
    if (wanted.isNotEmpty) {
      var total = wanted.fold(0, (a, l) => a + l.bytes), before = 0, now = 0, waiting = false;
      final all = Stopwatch()..start();
      void show() => onProgress?.call(LogProgress.copying(before + now, total, waiting: waiting));
      show();
      final tools = await stop.over(
        adb!.shell('command -v gzip; command -v nice').timeout(const Duration(seconds: 10)).then((r) => r.output, onError: (_) => ''),
      );
      final still = Stopwatch()..start();
      final watch = Timer.periodic(quiet ~/ 5, (_) {
        // Again until it lands: the copy may not have begun when it was asked.
        if (stop.asked) unawaited(adb.cancelLog());
        if (!waiting && still.elapsed >= quiet) {
          waiting = true;
          show();
        }
      });
      unawaited(stop._asked.future.then((_) => adb.cancelLog()));
      var copied = 0;
      try {
        for (final (i, l) in wanted.indexed) {
          stop.check();
          final to = File('${(await Directory('${work.path}/${l.folder}').create()).path}/${l.name}');
          final took = Stopwatch()..start();
          String? why;
          now = 0;
          still.reset();
          try {
            final r = await _copyLog(adb, l, to.path, tools, log, stop, (bytes) {
              // One being written to grows past the size it was listed with.
              now = min(bytes, l.bytes);
              waiting = false;
              still.reset();
              show();
            });
            if (r.bytes > l.bytes) await _dropHalfLine(to);
            pulled++;
            copied += r.bytes;
            log.add(
              'log copy: ${l.kind?.name} file ${i + 1} of ${wanted.length}: ${formatBytes(r.bytes)} in ${seconds(took.elapsed)}'
              '${r.gzip ? ', compressed' : ''}',
            );
            if (r.bytes != l.bytes && RegExp(r'\.\d+\.jsonl$').hasMatch(l.name)) {
              notes.add('${l.folder}/${l.name}: replaced while it was read, so some lines may be there twice');
            }
          } on LogCopyStopped catch (e) {
            if (e.why == LogCopyEnd.cancelled) throw const LogShareCancelled();
            why = 'the scooter stopped sending it';
          } on AdbFailure {
            why = 'could not be read';
          }
          stop.check();
          if (why != null) {
            failed++;
            if (to.existsSync()) await to.delete();
            notes.add('missing: ${l.folder}/${l.name} (${formatBytes(l.bytes)}), $why');
            log.add('log copy: ${l.kind?.name} file ${i + 1} of ${wanted.length} given up on after ${seconds(took.elapsed)}: $why');
            total -= l.bytes;
          } else {
            before += l.bytes;
          }
          now = 0;
          waiting = false;
          show();
          // Not another half minute for each file of a scooter that is gone.
          if (why != null && !await stop.over(answers(adb))) {
            for (final m in wanted.skip(i + 1)) {
              failed++;
              notes.add('missing: ${m.folder}/${m.name} (${formatBytes(m.bytes)}), the scooter stopped answering');
            }
            log.add('log copy: the scooter stopped answering, ${wanted.length - i - 1} left out');
            break;
          }
        }
      } finally {
        watch.cancel();
      }
      log.add('log copy: $pulled of ${wanted.length} files, ${formatBytes(copied)} in ${seconds(all.elapsed)}');
    }
    ({String text, int entries})? crashes;
    final wantCrashes = adb != null && kinds.contains(LogKind.scooterCrashes);
    if (wantCrashes) {
      onProgress?.call(const LogProgress.step("Reading the scooter's crash records…"));
      crashes = await stop.over(readCrashRecords(adb));
      if (crashes != null && crashes.entries > 0) {
        final sub = await Directory('${work.path}/scooter').create();
        await File('${sub.path}/system-crashes.txt').writeAsString(crashes.text);
      }
    }
    if (summary != null) {
      await File('${work.path}/summary.txt').writeAsString([
        summary,
        ...notes,
        if (wantCrashes)
          'scooter crash records: ${crashes == null ? 'could not be read' : crashes.entries == 0 ? 'none' : '${crashes.entries} entries'}',
        '',
      ].join('\n'));
    }
    // Last, so it tells how the copying went.
    if (kinds.contains(LogKind.companion)) await File('${work.path}/companion.log').writeAsString(log.read());

    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    final zip = File('${dir.path}/opendash-companion-logs-$stamp.zip');
    onProgress?.call(const LogProgress.step('Making the zip…'));
    final zipping = Stopwatch()..start();
    await _makeZip(zip.path, {
      for (final f in work.listSync(recursive: true).whereType<File>()) f.path.substring(work.path.length + 1): f.path,
    }, stop);
    log.add('log zip: ${formatBytes(await zip.length())} in ${seconds(zipping.elapsed)}');
    return LogBundle(zip, pulled: pulled, failed: failed);
  } finally {
    if (work.existsSync()) await work.delete(recursive: true);
  }
}

/// Zips [files] (path in the zip to path on the phone) away from the screen's
/// own thread: tens of megabytes would stop it for seconds.
Future<void> _makeZip(String to, Map<String, String> files, LogCancel stop) async {
  final done = ReceivePort();
  final worker = await Isolate.spawn(_zipFiles, (done.sendPort, to, files), onError: done.sendPort, onExit: done.sendPort);
  try {
    final end = await stop.over(done.first);
    if (end != true) throw FileSystemException("couldn't make the zip${end is List ? ': ${end.first}' : ''}");
  } finally {
    worker.kill(priority: Isolate.immediate);
    done.close();
  }
}

Future<void> _zipFiles((SendPort, String, Map<String, String>) job) async {
  final (done, to, files) = job;
  final enc = ZipFileEncoder()..create(to);
  for (final MapEntry(key: name, value: path) in files.entries) {
    await enc.addFile(File(path), name);
  }
  await enc.close();
  done.send(true);
}
