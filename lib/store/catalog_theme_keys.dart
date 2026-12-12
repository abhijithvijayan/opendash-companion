import 'dart:convert';

import 'pack_handoff.dart' show cleanText;
import 'sources.dart';

/// A source the catalogue vouches for, shown as Recommended.
class RecommendedSource {
  const RecommendedSource({required this.name, required this.url, required this.key, required this.blurb});
  final String name, url, key, blurb;
}

/// A source the catalogue warns about, by its key or its address.
class FlaggedSource {
  const FlaggedSource({this.key, this.url, required this.reason, required this.severity});
  final String? key, url;
  final String reason;

  /// `warn` or `remove`, as for flagged apps.
  final String severity;

  bool matches(String sourceUrl, String sourceKey) => (key != null && key == sourceKey) || (url != null && sameSourceUrl(url!, sourceUrl));
}

/// A pack never to offer or send: one file by its hash, or a publisher's
/// pack by space and id, up to [maxVersion] when given.
class WithdrawnPack {
  const WithdrawnPack({this.sha256, this.space, this.id, this.maxVersion, required this.message});
  final String? sha256, space, id;
  final int? maxVersion;
  final String message;

  bool matches({required String sha, required String space, required String id, required int version}) =>
      sha256 != null
          ? sha256 == sha
          : this.space == space && this.id == id && (maxVersion == null || version <= maxVersion!);
}

/// The theme store's keys of the catalogue in use, all optional:
/// `themeSources`, `flaggedThemeSources`, `withdrawnPacks`. Anything that
/// does not read is left out on its own.
class CatalogThemeKeys {
  const CatalogThemeKeys({this.recommended = const [], this.flagged = const [], this.withdrawn = const []});
  final List<RecommendedSource> recommended;
  final List<FlaggedSource> flagged;
  final List<WithdrawnPack> withdrawn;

  static const none = CatalogThemeKeys();

  static final _sha = RegExp(r'^[0-9a-f]{64}$');
  static final _space = RegExp(r'^(local|[0-9a-f]{16})$');
  static final _id = RegExp(r'^[a-z][a-z0-9-]{2,23}$');

  static String? _text(Object? v, int max) {
    if (v is! String) return null;
    final t = cleanText(v.length > max * 4 ? v.substring(0, max * 4) : v, max);
    return t.isEmpty ? null : t;
  }

  static List<Map> _list(Map j, String key) => j[key] is List ? [for (final e in j[key] as List) if (e is Map) e] : const [];

  static CatalogThemeKeys parse(String? json) {
    if (json == null) return none;
    final Object? j;
    try {
      j = jsonDecode(json);
    } on FormatException {
      return none;
    }
    if (j is! Map) return none;
    final recommended = <RecommendedSource>[];
    for (final e in _list(j, 'themeSources')) {
      final name = _text(e['name'], 24), url = e['url'], key = e['key'] is String ? normalizeKey(e['key'] as String) : null;
      if (name == null || url is! String || !sourceAddress(url) || key == null) continue;
      recommended.add(RecommendedSource(name: name, url: url, key: key, blurb: _text(e['blurb'], 120) ?? ''));
    }
    final flagged = <FlaggedSource>[];
    for (final e in _list(j, 'flaggedThemeSources')) {
      final key = e['key'] is String ? normalizeKey(e['key'] as String) : null, url = e['url'];
      final reason = _text(e['reason'], 280);
      if ((key == null && (url is! String || !sourceAddress(url))) || reason == null) continue;
      flagged.add(FlaggedSource(key: key, url: url is String && sourceAddress(url) ? url : null, reason: reason, severity: e['severity'] == 'remove' ? 'remove' : 'warn'));
    }
    final withdrawn = <WithdrawnPack>[];
    for (final e in _list(j, 'withdrawnPacks')) {
      final message = _text(e['message'], 280) ?? 'Withdrawn.';
      final sha = e['sha256'], space = e['space'], id = e['id'], max = e['maxVersion'];
      if (sha is String && _sha.hasMatch(sha)) {
        withdrawn.add(WithdrawnPack(sha256: sha, message: message));
      } else if (sha == null && space is String && _space.hasMatch(space) && id is String && _id.hasMatch(id) && (max == null || max is int)) {
        withdrawn.add(WithdrawnPack(space: space, id: id, maxVersion: max as int?, message: message));
      }
    }
    return CatalogThemeKeys(recommended: recommended, flagged: flagged, withdrawn: withdrawn);
  }

  /// Why the pack is withdrawn, or null.
  String? withdrawnWhy({required String sha, required String space, required String id, required int version}) {
    for (final w in withdrawn) {
      if (w.matches(sha: sha, space: space, id: id, version: version)) return w.message;
    }
    return null;
  }

  /// Whether the pack [p] of [space] is withdrawn whatever its file: by id, or
  /// by the hash the index gives.
  String? withdrawnEntry(IndexPack p, String space) => withdrawnWhy(sha: p.sha256, space: space, id: p.id, version: p.version);

  FlaggedSource? flagFor(String url, String key) {
    for (final f in flagged) {
      if (f.matches(url, key)) return f;
    }
    return null;
  }

  bool recommends(String url, String key) => recommended.any((r) => r.key == key && sameSourceUrl(r.url, url));
}
