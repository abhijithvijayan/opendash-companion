import 'dart:convert';

import 'ids.dart';

({String? versionName, int? versionCode}) parseDumpsysVersion(String out) {
  final code = RegExp(r'versionCode=(\d+)').firstMatch(out);
  final name = RegExp(r'versionName=(\S+)').firstMatch(out);
  return (
    versionName: name?.group(1),
    versionCode: code == null ? null : int.parse(code.group(1)!),
  );
}

/// When the package was last installed or updated, as `dumpsys package` prints
/// it. It changes with every install, also one of the same build.
String? parseLastUpdateTime(String out) => RegExp(r'lastUpdateTime=(.+)').firstMatch(out)?.group(1)?.trim();

String? parseHomeActivity(String out) {
  final lines = out
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && l.contains('/') && !l.contains(' '));
  return lines.isEmpty ? null : lines.last;
}

({int? physical, int? override}) parseDensity(String out) {
  int? read(String label) {
    final m = RegExp('$label density: (\\d+)').firstMatch(out);
    return m == null ? null : int.parse(m.group(1)!);
  }

  return (physical: read('Physical'), override: read('Override'));
}

List<String> parseThirdPartyPackages(String out) => [
  for (final line in out.split('\n'))
    if (line.trim().startsWith('package:'))
      if (line.trim().substring(8) case final pkg
          when pkg.isNotEmpty &&
              !isStockPackage(pkg) &&
              pkg != kCompanionPackage &&
              pkg != kHelperPackage)
        pkg,
];

/// OpenDash's answer: send updates by itself ([auto]), the build it runs and
/// the build its rider skipped.
class OpenDashAccepts {
  const OpenDashAccepts({
    required this.auto,
    required this.installed,
    required this.skipped,
    this.usage,
    this.beta,
  });
  final bool auto;
  final int installed;
  final int skipped;
  final Map<String, Object?>? usage;

  /// OpenDash's update channel; null from one that does not say.
  final bool? beta;
}

Map<String, Object?>? _json(String out) {
  try {
    final m = jsonDecode(out.trim());
    return m is Map ? m.cast<String, Object?>() : null;
  } on FormatException {
    return null;
  }
}

OpenDashAccepts? parseAccepts(String out) {
  final m = _json(out);
  final auto = m?['auto'];
  final installed = m?['installed'];
  final skipped = m?['skipped'];
  if (auto is! bool || installed is! int || skipped is! int) return null;
  final usage = m?['usage'];
  return OpenDashAccepts(
    auto: auto,
    installed: installed,
    skipped: skipped,
    usage: usage is Map ? usage.cast<String, Object?>() : null,
    beta: m?['beta'] is bool ? m!['beta'] as bool : null,
  );
}

int? parseStagedBuild(String out) => switch (_json(out)?['build']) {
  final int b => b,
  _ => null,
};

/// The APK `pm path` names for a package: its base.apk when it is split.
String? parsePmPath(String out) {
  final paths = [
    for (final l in const LineSplitter().convert(out))
      if (l.trim().startsWith('package:')) l.trim().substring('package:'.length),
  ];
  return paths.where((p) => p.endsWith('/base.apk')).firstOrNull ?? paths.firstOrNull;
}
