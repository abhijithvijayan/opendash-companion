import 'dart:convert';

import '../state/prefs.dart';
import 'sources.dart' show sameSourceUrl;

/// A pack this app sent to a scooter.
class SentPack {
  const SentPack({required this.space, required this.id, required this.version, required this.sha256, required this.name});
  final String space, id, sha256, name;
  final int version;

  String get key => '$space/$id';

  Map<String, Object?> toJson() => {'space': space, 'id': id, 'version': version, 'sha256': sha256, 'name': name};

  static SentPack? fromJson(Object? j) => switch (j) {
        {'space': String space, 'id': String id, 'version': int version, 'sha256': String sha, 'name': String name} =>
          SentPack(space: space, id: id, version: version, sha256: sha, name: name),
        _ => null,
      };
}

/// A source the rider added: its index address and pinned key, and the
/// newest verified index seen from it.
class StoredSource {
  const StoredSource({required this.url, required this.key, required this.name, this.issued = 0, this.indexJson, this.indexSig, this.addedAt = 0});
  final String url, key, name;
  final int issued, addedAt;

  /// The last index taken, verified when taken, and its signature: the
  /// gallery's pair goes to the scooter with a gallery pack, which proves
  /// there that the pack is the gallery's.
  final String? indexJson;
  final String? indexSig;

  /// One source per address and key: the same address with another key is
  /// another source.
  String get sourceId => '$key $url';

  /// Whether this is the source at [url] signed by [key], however either
  /// address is written.
  bool isAt(String url, String key) => this.key == key && sameSourceUrl(this.url, url);

  StoredSource copyWith({String? name, int? issued, String? indexJson, String? indexSig}) => StoredSource(
      url: url,
      key: key,
      name: name ?? this.name,
      issued: issued ?? this.issued,
      indexJson: indexJson ?? this.indexJson,
      indexSig: indexSig ?? this.indexSig,
      addedAt: addedAt);

  Map<String, Object?> toJson() => {'url': url, 'key': key, 'name': name, 'issued': issued, 'index': indexJson, 'sig': ?indexSig, 'addedAt': addedAt};

  static StoredSource? fromJson(Object? j) => switch (j) {
        {'url': String url, 'key': String key, 'name': String name} => StoredSource(
            url: url,
            key: key,
            name: name,
            issued: j['issued'] is int ? j['issued'] as int : 0,
            indexJson: j['index'] is String ? j['index'] as String : null,
            indexSig: j['sig'] is String ? j['sig'] as String : null,
            addedAt: j['addedAt'] is int ? j['addedAt'] as int : 0,
          ),
        _ => null,
      };
}

/// What the theme store keeps on the phone, in [Prefs]: versions of the
/// rider's own packs, what was sent to which scooter, the sources, and the
/// rider's answers.
class StoreBook {
  StoreBook(this._prefs);
  final Prefs _prefs;

  Object? _read(String name) {
    try {
      final s = _prefs.themeStore(name);
      return s == null ? null : jsonDecode(s);
    } on FormatException {
      return null;
    }
  }

  Future<void> _write(String name, Object? value) => _prefs.setThemeStore(name, value == null ? null : jsonEncode(value));

  Map<String, int> get _versions => {
        for (final e in (_read('own_versions') as Map? ?? const {}).entries)
          if (e.key is String && e.value is int) e.key as String: e.value as int,
      };

  /// The version the rider's own pack [id] goes out as next: one above the last sent or saved.
  int nextOwnVersion(String id) => (_versions[id] ?? 0) + 1;

  Future<void> recordOwnVersion(String id, int version) async {
    final v = _versions;
    if ((v[id] ?? 0) < version) await _write('own_versions', {...v, id: version});
  }

  Map<String, Map<String, SentPack>> get _sent {
    final out = <String, Map<String, SentPack>>{};
    for (final e in (_read('sent') as Map? ?? const {}).entries) {
      if (e.key is! String || e.value is! List) continue;
      out[e.key as String] = {for (final p in [for (final j in e.value as List) ?SentPack.fromJson(j)]) p.key: p};
    }
    return out;
  }

  Future<void> _saveSent(Map<String, Map<String, SentPack>> sent) =>
      _write('sent', {for (final e in sent.entries) e.key: [for (final p in e.value.values) p.toJson()]});

  /// What was sent to [scooter], by `space/id`.
  Map<String, SentPack> sentTo(String scooter) => _sent[scooter] ?? const {};

  /// Every scooter's, for the update check.
  Map<String, Map<String, SentPack>> get allSent => _sent;

  Future<void> recordSent(String scooter, Iterable<SentPack> packs) async {
    final sent = _sent;
    sent[scooter] = {...?sent[scooter], for (final p in packs) p.key: p};
    await _saveSent(sent);
  }

  /// Forgets on this phone what was sent from [space] (a removed source).
  Future<void> forgetSpace(String space) async {
    final sent = _sent;
    for (final s in sent.values) {
      s.removeWhere((_, p) => p.space == space);
    }
    await _saveSent(sent);
  }

  List<StoredSource> get sources => [for (final j in _read('sources') as List? ?? const []) ?StoredSource.fromJson(j)];

  Future<void> saveSources(List<StoredSource> sources) => _write('sources', [for (final s in sources) s.toJson()]);

  /// Whether the warning on adding an unvouched source was shown.
  bool get trustWarned => _read('trust_warned') == true;
  Future<void> setTrustWarned() => _write('trust_warned', true);

  Map<String, int> get _kept => {
        for (final e in (_read('flag_kept') as Map? ?? const {}).entries)
          if (e.key is String && e.value is int) e.key as String: e.value as int,
      };

  /// When the rider kept a flagged source (ms), by `sourceId|reason`; null
  /// when they have not, or the flag changed since.
  int? flagKeptAt(String sourceId, String reason) => _kept['$sourceId|$reason'];

  Future<void> keepFlagged(String sourceId, String reason, int at) => _write('flag_kept', {..._kept, '$sourceId|$reason': at});

  /// The last pack OpenDash refused: its SHA-256, OpenDash's reason and the
  /// OpenDash build that refused it. The same bytes to the same build are
  /// refused again, so they are not sent again.
  ({String sha, String reason, int build})? get lastRefused => switch (_read('last_refused')) {
        {'sha': String sha, 'reason': String reason, 'build': int build} => (sha: sha, reason: reason, build: build),
        _ => null,
      };

  Future<void> setLastRefused(String sha, String reason, int build) =>
      _write('last_refused', {'sha': sha, 'reason': reason, 'build': build});

  /// Why [shas] would be refused again by OpenDash [build]; null when not known to be.
  String? refusedAgain(Iterable<String> shas, int? build) {
    final r = lastRefused;
    if (r == null || build == null || r.build != build || !shas.contains(r.sha)) return null;
    return r.reason;
  }

  /// Updates already announced, as `space/id@version`.
  Set<String> get announced => {for (final s in _read('announced') as List? ?? const []) if (s is String) s};
  Future<void> setAnnounced(Set<String> v) => _write('announced', v.toList());
}
