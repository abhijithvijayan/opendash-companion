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
String? parseLastUpdateTime(String out) =>
    RegExp(r'lastUpdateTime=(.+)').firstMatch(out)?.group(1)?.trim();

String? parseHomeActivity(String out) {
  final lines = out
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && l.contains('/') && !l.contains(' '));
  return lines.isEmpty ? null : lines.last;
}

/// The app's name as its manifest gives it, from `cmd package
/// query-activities … -p` for the package: the first ApplicationInfo's
/// `nonLocalizedLabel`. Null when the name is a resource (Android prints
/// `null` then) or the answer has none.
String? parseAppLabel(String out) {
  final m = RegExp(r'nonLocalizedLabel=(.*?) icon=').firstMatch(out);
  final label = m?.group(1)?.trim();
  return label == null || label.isEmpty || label == 'null' ? null : label;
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
              pkg != kHelperPackage &&
              pkg != kLinkEnginePackage)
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
    this.themeReceipts,
    this.themeRatings,
    this.localPacks = const {},
    this.ratingKey,
  });
  final bool auto;
  final int installed;
  final int skipped;
  final Map<String, Object?>? usage;

  /// OpenDash's update channel; null from one that does not say.
  final bool? beta;

  /// Protocol version for correlated theme and picture handoff results.
  final int? themeReceipts;
  final int? themeRatings;

  /// The version of each theme the rider made (`local` space) that OpenDash
  /// has, installed or waiting for Keep; empty from one that does not say.
  final Map<String, int> localPacks;

  /// Not secret: the key this phone derives the scooter + phone rating id
  /// from (with [themeRatings] 2).
  final String? ratingKey;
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
    themeReceipts: m?['themeReceipts'] is int
        ? m!['themeReceipts'] as int
        : null,
    themeRatings: m?['themeRatings'] is int ? m!['themeRatings'] as int : null,
    ratingKey: switch (m?['ratingKey']) {
      final String k when RegExp(r'^[0-9a-f]{64}$').hasMatch(k) => k,
      _ => null,
    },
    localPacks: {
      if (m?['localPacks'] case final Map<String, Object?> local)
        for (final e in local.entries)
          if (e.value case final int v when v > 0 && e.key.length <= 24) e.key: v,
    },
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
      if (l.trim().startsWith('package:'))
        l.trim().substring('package:'.length),
  ];
  return paths.where((p) => p.endsWith('/base.apk')).firstOrNull ??
      paths.firstOrNull;
}

/// What OpenDash said when asked, over adb, whether the scooter may restart
/// (its `CompanionQuery.kt`). [answered] false: no OpenDash, one from before
/// the question, one not running, or one too stuck to answer in time.
class RestartCheck {
  const RestartCheck({
    required this.answered,
    this.live = false,
    this.ok = false,
    this.why,
  });
  static const unknown = RestartCheck(answered: false);

  final bool answered;

  /// OpenDash sees the scooter's own data; false, it can't tell park.
  final bool live;

  /// Parked, at a proven standstill and unplugged.
  final bool ok;

  /// Why not, in OpenDash's words, when [live] and not [ok].
  final String? why;

  /// The scooter itself says no: moving, motor on or charging.
  bool get blocked => answered && live && !ok;

  /// Checked and parked: no need to ask the rider.
  bool get cleared => answered && live && ok;
}

/// OpenDash's reason for a [RestartCheck.blocked] answer, as a sentence.
String restartRefusal(RestartCheck c) =>
    '${(c.why ?? 'Park the scooter to restart').replaceFirst(RegExp(r'\.$'), '')}.';

/// The JSON object an OpenDash that answered an ordered broadcast left as
/// its result (`result=1, data="{…}"`); null for anything else.
Map<String, Object?>? parseBroadcastAnswer(String out) {
  final m = RegExp(
    r'^Broadcast completed: result=(-?\d+)(?:, data="(.*)")?\s*$',
    multiLine: true,
  ).firstMatch(out);
  if (m == null || m.group(1) != '1' || m.group(2) == null) return null;
  try {
    final j = jsonDecode(m.group(2)!);
    return j is Map ? j.cast<String, Object?>() : null;
  } catch (_) {
    return null;
  }
}

/// `am broadcast`'s report of the ordered broadcast's result: `result=1,
/// data="{…}"` from an OpenDash that answered, `result=0` otherwise.
RestartCheck parseRestartCheck(String out) {
  final j = parseBroadcastAnswer(out);
  if (j == null || j['live'] is! bool || j['ok'] is! bool) {
    return RestartCheck.unknown;
  }
  final why = j['why'];
  return RestartCheck(
    answered: true,
    live: j['live'] as bool,
    ok: j['ok'] as bool,
    why: why is String && why.isNotEmpty ? why : null,
  );
}
