import 'dart:io';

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

class LogBundle {
  const LogBundle(this.zip, {this.pulled = 0, this.failed = 0});
  final File zip;

  /// Scooter files that made it in, and ones that couldn't be read.
  final int pulled;
  final int failed;
}

/// Zips the chosen [kinds] into [dir] (cleared first, so only the newest
/// bundle is kept): this app's log, and from [remote] (the scooter's listing)
/// the files of the chosen kinds, pulled over [adb]. A file that can't be
/// pulled is left out and counted in [LogBundle.failed]. The scooter's crash
/// records go in a file of their own, and can't fail the bundle.
Future<LogBundle> buildLogBundle(
  AppLog log,
  Directory dir, {
  Adb? adb,
  List<ScooterLog> remote = const [],
  Set<LogKind> kinds = const {LogKind.companion, LogKind.openDash},
  String? summary,
  void Function(int done, int total)? onProgress,
}) async {
  if (dir.existsSync()) await dir.delete(recursive: true);
  final work = await Directory('${dir.path}/work').create(recursive: true);

  if (kinds.contains(LogKind.companion)) await File('${work.path}/companion.log').writeAsString(log.read());
  if (summary != null) await File('${work.path}/summary.txt').writeAsString('$summary\n');

  final wanted = adb == null
      ? const <ScooterLog>[]
      : [
          for (final l in remote)
            if (kinds.contains(l.kind)) l,
        ];
  var pulled = 0, failed = 0;
  onProgress?.call(0, wanted.length);
  for (final (i, l) in wanted.indexed) {
    final sub = Directory('${work.path}/${l.folder}');
    await sub.create();
    try {
      await adb!.pull(l.remotePath, '${sub.path}/${l.name}');
      pulled++;
    } on AdbFailure {
      failed++;
    }
    onProgress?.call(i + 1, wanted.length);
  }
  if (adb != null && kinds.contains(LogKind.scooterCrashes)) {
    final crashes = await readCrashRecords(adb);
    if (crashes != null && crashes.entries > 0) {
      final sub = await Directory('${work.path}/scooter').create();
      await File('${sub.path}/system-crashes.txt').writeAsString(crashes.text);
    }
    if (summary != null) {
      await File('${work.path}/summary.txt').writeAsString(
        'scooter crash records: ${crashes == null ? 'could not be read' : crashes.entries == 0 ? 'none' : '${crashes.entries} entries'}\n',
        mode: FileMode.append,
      );
    }
  }
  for (final d in work.listSync().whereType<Directory>()) {
    if (d.listSync().isEmpty) await d.delete();
  }

  final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
  final zip = File('${dir.path}/opendash-companion-logs-$stamp.zip');
  final enc = ZipFileEncoder()..create(zip.path);
  for (final f in work.listSync(recursive: true).whereType<File>()) {
    await enc.addFile(f, f.path.substring(work.path.length + 1));
  }
  await enc.close();
  await work.delete(recursive: true);
  return LogBundle(zip, pulled: pulled, failed: failed);
}
