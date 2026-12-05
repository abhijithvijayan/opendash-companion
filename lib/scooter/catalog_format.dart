// The catalogue file's format, shared with the companion: it keeps a
// verbatim copy of this file, so it imports nothing from OpenDash.

import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Where the signed catalogue is published (`catalog.json`, with `catalog.json.sig`
/// beside it). A fork points it at its own.
const kCatalogUrl = String.fromEnvironment(
  'CATALOG_URL',
  defaultValue: 'https://abhijithvijayan.github.io/opendash/catalog/v1/catalog.json',
);

/// The Ed25519 public key a fetched catalogue must be signed with, as base64
/// of its 32 raw bytes. A fork sets its own. The private half signs the
/// file in .github/workflows/catalog.yml, which checks it against this line.
const kCatalogPublicKey = String.fromEnvironment('CATALOG_PUBLIC_KEY', defaultValue: 'ScWXCRct9cQ/jSX+j3wihxKxsMzxtMcyZkIURuHXmBA=');

/// The highest `schema` this build understands. A file with a higher one is
/// ignored: it says something an older build would get wrong.
const kCatalogMaxSchema = 1;

/// Entries the code reads by id. A catalogue may hide them but not drop them.
const kRequiredCatalogIds = {'carplay', 'maps', 'ota-shield'};

/// The apps of the last OpenDash that carried its list in the code. One
/// updating from it has no entry of its own for an app it installed, so
/// these may be hidden, never removed: a rider who has one keeps its tile
/// and its updates.
const kLegacyCatalogIds = {
  'android-auto',
  'carplay',
  'brave',
  'browser',
  'maps',
  'newpipe',
  'weather',
  'localsend',
  'file-manager',
  'terminal',
  'ota-shield',
};

/// The first OpenDash build that reads the list from GitHub Pages: any
/// build above 0.4.0's 40000 (OpenDash's scripts/build-number.sh), the
/// last release that carried the list in its code. The next version was
/// not chosen when this was set; every version after 0.4.0 numbers above
/// it. An older OpenDash shows only the apps it was built with.
const kFirstCatalogBuild = 40001;

/// The first OpenDash build that reads `channel` and `themes`. One before
/// it ignores both and shows a beta entry to every rider, so a beta entry
/// asks for at least this build. The same as [kFirstCatalogBuild], so the
/// two must ship in the same release; raise this if a release ever carries
/// the list without channels.
const kFirstChannelBuild = 40001;

class CatalogDoc {
  const CatalogDoc({required this.schema, required this.issued, required this.apps, this.themes = const [], this.flagged = const []});

  final int schema;

  /// A counter raised on every change, so an old signed copy can be told
  /// from a new one and not replayed.
  final int issued;

  /// The entries as they are in the file, unknown fields and all, in
  /// display order.
  final List<Map<String, Object?>> apps;

  /// The theme entries, as written and in order: `{id, name, blurb?,
  /// channel?, withdrawn?, message?, minOpenDash?}`. Empty for a file
  /// without them.
  final List<Map<String, Object?>> themes;

  /// Apps to warn riders about, as written: `{id, name, reason, signers?,
  /// packages?, packagePrefixes?}`. An installed app matches by a signing
  /// certificate (SHA-256, lowercase hex) or by its package ([flaggedFor]).
  /// Empty for a file without them; a build before them ignores them.
  final List<Map<String, Object?>> flagged;
}

/// The [flagged] entry that installed app [package] matches, signed by
/// [signers] (its certificates' SHA-256, null when unread), else null. A
/// certificate is the sure match, since any APK can take a package name.
Map<String, Object?>? flaggedFor(List<Map<String, Object?>> flagged, String package, List<String>? signers) {
  final certs = {for (final c in signers ?? const <String>[]) c.toLowerCase().replaceAll(':', '')};
  for (final e in flagged) {
    final keys = e['signers'], names = e['packages'], prefixes = e['packagePrefixes'];
    if (keys is List && keys.any((k) => k is String && certs.contains(k.toLowerCase()))) return e;
    if (names is List && names.contains(package)) return e;
    if (prefixes is List && prefixes.any((p) => p is String && p.isNotEmpty && package.startsWith(p))) return e;
  }
  return null;
}

/// Whether [e] can be shown: an id, and a name and reason to show.
bool _flagUsable(Object? e) => e is Map<String, Object?> && e['id'] is String && e['name'] is String && e['reason'] is String;

/// The numbers a version starts with, and its pre-release label if it has
/// one. Any other label is the name of a build, not a version: Organic
/// Maps tags `2026.11.11-39-android` and calls the app `2026.11.11-39-Web`,
/// which was once offered as an update to itself. A pre-release label does
/// count: an installed 4.0.0-beta2 is not the 4.0.0 release.
({String numbers, String pre}) versionParts(String v) {
  v = v.replaceFirst(RegExp(r'^[vV]\.?'), '');
  final numbers = RegExp(r'^[0-9]+(?:[.\-][0-9]+)*').stringMatch(v) ?? '';
  final pre =
      RegExp(r'(alpha|beta|rc|pre|dev)[.\-]?[0-9]*', caseSensitive: false).stringMatch(v.substring(numbers.length)) ?? '';
  return (numbers: numbers, pre: pre.toLowerCase());
}

/// Whether [a] and [b] name the same version: the same numbers and the
/// same pre-release label (`v0.29.3` is 0.29.3). Never an empty [b].
bool versionSame(String a, String b) {
  if (b.isEmpty) return false;
  final x = versionParts(a), y = versionParts(b);
  return x.numbers == y.numbers && x.pre == y.pre;
}

/// Whether [a] is newer than [b]: by its numbers, and at the same numbers a
/// release is newer than a pre-release of it. One that does not start with
/// numbers is compared only for being different.
bool versionNewer(String a, String b) {
  if (versionSame(a, b)) return false;
  final x = versionParts(a), y = versionParts(b);
  if (x.numbers.isEmpty || y.numbers.isEmpty) return true;
  final p = x.numbers.split(RegExp(r'[.\-]')).map(int.parse).toList();
  final q = y.numbers.split(RegExp(r'[.\-]')).map(int.parse).toList();
  for (var i = 0; i < p.length || i < q.length; i++) {
    final m = i < p.length ? p[i] : 0;
    final n = i < q.length ? q[i] : 0;
    if (m != n) return m > n;
  }
  return x.pre.isEmpty && y.pre.isNotEmpty;
}

/// Whether app entry [e] holds riders off [version]: it is in the entry's
/// `skipVersions`, or newer than its `maxVersion`. OpenDash neither offers
/// such a release nor keeps a rider on one; the companion says so. A
/// version without numbers cannot be put against `maxVersion`, so only
/// `skipVersions` can hold it.
bool versionHeld(Map e, String version) {
  final skip = e['skipVersions'], max = e['maxVersion'];
  if (skip is List && skip.any((s) => s is String && versionSame(s, version))) return true;
  if (max is! String || max.isEmpty || versionParts(version).numbers.isEmpty) return false;
  return versionNewer(version, max);
}

/// Whether [e] (an app or a theme) is on the beta channel.
bool isBeta(Map e) => e['channel'] == 'beta';

/// Whether [e]'s channel is one a build knows: none (stable), `stable` or
/// `beta`. An entry that fails is dropped on its own.
bool channelOk(Map e) => !e.containsKey('channel') || e['channel'] == 'stable' || e['channel'] == 'beta';

/// Whether [e] is offered to a rider on the beta channel or not ([beta]),
/// on OpenDash build [build]: not when hidden, revoked or withdrawn, not a
/// beta entry to a stable rider, and not one for a newer build.
bool visibleOn(Map e, {required bool beta, required int build}) {
  if (e['hidden'] == true || e['revoked'] == true || e['withdrawn'] == true) return false;
  if (isBeta(e) && !beta) return false;
  final min = e['minOpenDash'];
  return (min is int ? min : 0) <= build;
}

/// The catalogue in [json], or null if it is not one this build can read.
/// Fields it does not know are kept in [CatalogDoc.apps],
/// [CatalogDoc.themes] and [CatalogDoc.flagged] and otherwise ignored.
CatalogDoc? parseCatalog(String json, {int maxSchema = kCatalogMaxSchema}) {
  try {
    final doc = jsonDecode(json);
    if (doc is! Map<String, Object?>) return null;
    final schema = doc['schema'], issued = doc['issued'], apps = doc['apps'], themes = doc['themes'], flagged = doc['flagged'];
    if (schema is! int || issued is! int || apps is! List) return null;
    if (themes != null && themes is! List) return null;
    if (schema < 1 || schema > maxSchema || issued < 1) return null;
    final entries = <Map<String, Object?>>[];
    for (final a in apps) {
      if (a is! Map<String, Object?> || a['id'] is! String) return null;
      entries.add(a);
    }
    return CatalogDoc(
      schema: schema,
      issued: issued,
      apps: entries,
      // One at a time: a theme that does not read is dropped, not the file.
      themes: [
        for (final t in (themes as List?) ?? const [])
          if (t is Map<String, Object?> && t['id'] is String) t,
      ],
      // Likewise one at a time, and a list that isn't one is left out.
      flagged: [
        if (flagged is List)
          for (final f in flagged)
            if (_flagUsable(f)) f as Map<String, Object?>,
      ],
    );
  } on FormatException {
    return null;
  }
}

/// Whether [bytes] are signed by [publicKeyB64] with [signatureB64] (raw
/// Ed25519, base64, as `openssl pkeyutl -sign -rawin` writes it). False on
/// anything that cannot be read.
Future<bool> verifyCatalog(List<int> bytes, String signatureB64, String publicKeyB64) async {
  try {
    final key = SimplePublicKey(base64.decode(publicKeyB64.trim()), type: KeyPairType.ed25519);
    final signature = Signature(base64.decode(signatureB64.trim()), publicKey: key);
    return await Ed25519().verify(bytes, signature: signature);
  } catch (_) {
    return false;
  }
}

/// Whether [fresh] is at least as new as the copy already held, so an old
/// signed file cannot bring back what a newer one removed.
bool notOlder(CatalogDoc fresh, int floor) => fresh.issued >= floor;
