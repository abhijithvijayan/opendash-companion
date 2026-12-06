import 'dart:convert';

import 'catalog_format.dart';

/// The first OpenDash build that reads and writes the handled notice ids
/// ([kOpenDashNoticesFile], [kCompanionNoticesFile]): 0.6.0-beta.7, the
/// first that honours `show` ([kFirstNoticeShowVersion]).
final kOpenDashNoticesBuild = openDashBuildOf(kFirstNoticeShowVersion)!;

/// OpenDash's handled ids for notices shown on both surfaces, in its inbox.
const kOpenDashNoticesFile = 'notices-handled.json';

/// This app's handled ids, left in OpenDash's inbox; OpenDash reads it once
/// and removes it.
const kCompanionNoticesFile = 'notices-pending.json';

/// Handled ids kept on the phone; the oldest go first past this, as on the
/// dashboard.
const kNoticesKept = 200;

/// The scooter as a notice aims at it, from the OpenDash last seen on it:
/// its build, its generation ('1'..'3'), its MoveOS major and its update
/// channel. Any of them null while unknown.
class NoticeScooter {
  const NoticeScooter({this.build, this.generation, this.moveOs, this.beta});

  final int? build;
  final int? generation;
  final int? moveOs;
  final bool? beta;

  Map<String, Object?> toJson() => {'build': build, 'gen': generation, 'moveos': moveOs, 'beta': beta};

  static NoticeScooter? fromJson(Object? m) {
    if (m is! Map) return null;
    int? asInt(Object? v) => v is int ? v : null;
    return NoticeScooter(
      build: asInt(m['build']),
      generation: asInt(m['gen']),
      moveOs: asInt(m['moveos']),
      beta: m['beta'] is bool ? m['beta'] as bool : null,
    );
  }

  /// What OpenDash build [build] said of itself in `accepts.json`'s usage
  /// payload ([payload], `gen` and `moveos` as it reports them), and its
  /// channel [beta].
  static NoticeScooter fromStatus({required int? build, Map<String, Object?>? payload, bool? beta}) {
    final gen = int.tryParse('${payload?['gen'] ?? ''}');
    final moveos = int.tryParse('${payload?['moveos'] ?? ''}'.split('.').first);
    // A Gen 3 says MoveOS 7 (its service's version); riders call it MoveOS 5.
    return NoticeScooter(build: build, generation: gen, moveOs: moveos == null ? null : (moveos >= 7 ? 5 : moveos), beta: beta);
  }
}

/// Whether [n] is for this phone now ([now], the phone's own clock): one
/// for the phone, before its `until`; [scooter] is the paired scooter's
/// OpenDash when known; [flagged], the flagged ids of the apps on the
/// scooter while connected (null otherwise); [beta], the channel this
/// phone follows.
///
/// A `phone` notice's versions are OpenDash's, so they are not this app's
/// to judge: its minVersion only keeps it off older dashboards. A `both`
/// notice is judged against the scooter's OpenDash; while that is unknown,
/// only one without OpenDash, generation or MoveOS targeting is shown.
bool phoneNoticeApplies(
  CatalogNotice n, {
  required DateTime now,
  NoticeScooter? scooter,
  Set<String>? flagged,
  bool beta = false,
}) {
  if (!n.onPhone) return false;
  if (n.from != null && now.isBefore(n.from!)) return false;
  if (n.until != null && !now.isBefore(n.until!)) return false;
  if (n.channels != null && !n.channels!.contains((scooter?.beta ?? beta) ? 'beta' : 'stable')) return false;
  if (n.ifFlagged != null && (flagged == null || !flagged.contains(n.ifFlagged))) return false;
  if (n.generations != null && (scooter?.generation == null || !n.generations!.contains(scooter!.generation))) return false;
  if (n.moveos != null && (scooter?.moveOs == null || !n.moveos!.contains(scooter!.moveOs))) return false;
  if (n.show == 'both') {
    final build = scooter?.build;
    int? of(String? v) => v == null ? null : openDashBuildOf(v);
    final min = of(n.minVersion), max = of(n.maxVersion), fixed = of(n.fixedIn);
    if (build == null || build == 0) {
      if (n.minVersion != null || n.maxVersion != null || n.fixedIn != null) return false;
    } else {
      if (min != null && build < min) return false;
      if (max != null && build > max) return false;
      if (fixed != null && build >= fixed) return false;
    }
  }
  return true;
}

/// The phone's notices to show: those that apply and are not handled,
/// highest kind first, then the newest.
List<CatalogNotice> phoneNoticeQueue(Iterable<CatalogNotice> all, {required bool Function(CatalogNotice) applies, required Set<String> handled}) =>
    [
      for (final n in all)
        if (!handled.contains(n.id) && applies(n)) n,
    ]..sort((a, b) => a.rank != b.rank ? a.rank.compareTo(b.rank) : b.order.compareTo(a.order));

/// Which of [queue] gets a system notification now, if any: at most one
/// per notice ever ([told]: notified, or seen on screen), and at most one a
/// day across all of them ([lastAt], the last one's time).
CatalogNotice? noticeToNotify(List<CatalogNotice> queue, {required Set<String> told, required DateTime? lastAt, required DateTime now}) {
  if (lastAt != null && now.difference(lastAt) < const Duration(days: 1)) return null;
  for (final n in queue) {
    if (!told.contains(n.id)) return n;
  }
  return null;
}

final _id = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');

/// The ids in a handled-notices file (`{"v":1,"handled":[...]}`), or null
/// for anything else. Only well-formed ids, at most [kNoticesKept].
Set<String>? parseHandledNotices(String raw) {
  Object? json;
  try {
    json = jsonDecode(raw.trim());
  } on FormatException {
    return null;
  }
  if (json is! Map || json['v'] != 1 || json['handled'] is! List) return null;
  return {
    for (final v in (json['handled'] as List).take(kNoticesKept))
      if (v is String && _id.hasMatch(v)) v,
  };
}

String handledNoticesPayload(Iterable<String> ids) => jsonEncode({'v': 1, 'handled': ids.toList()..sort()});

/// What a connection to the scooter changes: [handled], the phone's ids
/// after taking the scooter's ([fromScooter]) and forgetting `ifFlagged`
/// notices whose app has gone ([flagged]); and [send], the ids of notices
/// shown on both surfaces that the dashboard has not got yet.
({List<String> handled, List<String> send, List<String> forgotten}) syncHandledNotices({
  required Iterable<CatalogNotice> all,
  required List<String> handled,
  required Set<String>? fromScooter,
  required Set<String> flagged,
}) {
  final byId = {for (final n in all) n.id: n};
  bool gone(String id) {
    final f = byId[id]?.ifFlagged;
    return f != null && !flagged.contains(f);
  }

  final forgotten = [for (final id in handled) if (gone(id)) id];
  final next = [
    for (final id in handled) if (!gone(id)) id,
    for (final id in fromScooter ?? const <String>{})
      if (!handled.contains(id) && !gone(id)) id,
  ];
  final kept = next.length > kNoticesKept ? next.sublist(next.length - kNoticesKept) : next;
  final send = fromScooter == null
      ? const <String>[]
      : [
          for (final id in kept)
            if (byId[id] case final n? when n.onDash && n.onPhone && !fromScooter.contains(id)) id,
        ];
  return (handled: kept, send: send, forgotten: forgotten);
}
