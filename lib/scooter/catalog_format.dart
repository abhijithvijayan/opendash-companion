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
const kRequiredCatalogIds = {'carplay', 'maps'};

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
  const CatalogDoc({
    required this.schema,
    required this.issued,
    required this.apps,
    this.themes = const [],
    this.flagged = const [],
    this.notices = const [],
    this.links = const {},
    this.companionPage,
    this.projectPage,
    this.issuesPage,
    this.updateSources,
    this.themeSources = const [],
    this.flaggedThemeSources = const [],
    this.withdrawnPacks = const [],
    this.parts = const [],
  });

  /// The parts of OpenDash that are apps of their own ([CatalogPart]), that
  /// read. Empty for a file without them; a build before them ignores them.
  final List<CatalogPart> parts;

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

  /// Apps to warn riders about, as written: `{id, name, reason,
  /// leavesChanged?, severity?, signers?, packages?, packagePrefixes?}`,
  /// where `leavesChanged` says what removing the app does not undo on the
  /// scooter and `severity` how hard the dashboard asks ([flagSeverity]).
  /// An installed app matches by a signing
  /// certificate (SHA-256, lowercase hex) or by its package ([flaggedFor]).
  /// Empty for a file without them; a build before them ignores them.
  final List<Map<String, Object?>> flagged;

  /// Announcements to riders, as written (`readNotices` checks each one).
  /// Empty for a file without them; a build before them ignores them.
  final List<Object?> notices;

  /// Where the project is found, by name (`telegram`, `youtube`, `instagram`):
  /// only https addresses ([readLinks]). Empty for a file without them.
  final Map<String, String> links;

  /// Where the companion phone app is had (`links.companion`), when the
  /// file says; null keeps the build's own address. It is how a build is
  /// told of a new one after the first has gone (read 2026-12-22).
  final String? companionPage;

  /// The project's own page (`links.project`) and where a report goes
  /// (`links.issues`, given the report as `?body=`), when the file says;
  /// null keeps the build's own, on GitHub.
  final String? projectPage, issuesPage;

  /// Where release checks look, in order, in place of the built-in list
  /// ([readUpdateSources]); null keeps the built-in one.
  final List<UpdateSource>? updateSources;

  /// Theme sources the project vouches for, beside its own gallery: for the
  /// companion to offer. Empty for a file without them.
  final List<CatalogThemeSource> themeSources;

  /// Theme sources riders are warned about, for the companion.
  final List<CatalogFlaggedSource> flaggedThemeSources;

  /// Installed packs taken off the scooter as a withdrawn theme is.
  final List<CatalogWithdrawnPack> withdrawnPacks;
}

/// At most this many of each theme list are read; the rest are ignored.
const kThemeListMax = 64;

final _sha256 = RegExp(r'^[0-9a-f]{64}$');
final _packSpace = RegExp(r'^(local|[0-9a-f]{16})$');
final _packId = RegExp(r'^[a-z][a-z0-9-]{2,23}$');
final _unsafeText = RegExp(r'[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u2069\uFEFF]', unicode: true);

/// Plain text of at most [max] characters, or null.
String? _text(Object? v, int max, {bool empty = false}) =>
    v is String && (empty || v.isNotEmpty) && v.runes.length <= max && !_unsafeText.hasMatch(v) ? v : null;

/// A raw Ed25519 public key as base64, or null.
String? _edKey(Object? v) {
  if (v is! String || v.length > 64) return null;
  try {
    return base64.decode(v).length == 32 ? v : null;
  } on FormatException {
    return null;
  }
}

class CatalogThemeSource {
  const CatalogThemeSource({required this.name, required this.url, required this.key, this.blurb = ''});
  final String name, url, key, blurb;
}

class CatalogFlaggedSource {
  const CatalogFlaggedSource({this.key, this.url, required this.reason, this.severity = 'warn'});
  final String? key, url;
  final String reason;

  /// `remove` or `warn`, as [flagSeverity] reads an app's.
  final String severity;
}

/// One file by its [sha256], or a publisher's pack: [space] and [id], up to
/// [maxVersion] when given. A forger who borrows a space only gets their own
/// file withdrawn.
class CatalogWithdrawnPack {
  const CatalogWithdrawnPack.file(String this.sha256, {this.message = ''})
      : space = null,
        id = null,
        maxVersion = null;
  const CatalogWithdrawnPack.pack(String this.space, String this.id, {this.maxVersion, this.message = ''}) : sha256 = null;
  final String? sha256, space, id;
  final int? maxVersion;

  /// What the rider is told; empty for the default line.
  final String message;
}

List<CatalogThemeSource> readThemeSources(Object? raw) => [
      if (raw is List)
        for (final e in raw.take(kThemeListMax))
          if (e is Map)
            if ((_text(e['name'], 40), e['url'], _edKey(e['key'])) case (final String name, final String url, final String key) when httpsAddress(url))
              CatalogThemeSource(name: name, url: url, key: key, blurb: _text(e['blurb'], 120, empty: true) ?? ''),
    ];

List<CatalogFlaggedSource> readFlaggedThemeSources(Object? raw) => [
      if (raw is List)
        for (final e in raw.take(kThemeListMax))
          if (e is Map)
            if ((_edKey(e['key']), e['url'] is String && httpsAddress(e['url'] as String) ? e['url'] as String : null, _text(e['reason'], 200))
                case (final String? key, final String? url, final String reason) when key != null || url != null)
              CatalogFlaggedSource(key: key, url: url, reason: reason, severity: e['severity'] == 'remove' ? 'remove' : 'warn'),
    ];

List<CatalogWithdrawnPack> readWithdrawnPacks(Object? raw) {
  final out = <CatalogWithdrawnPack>[];
  if (raw is! List) return out;
  for (final e in raw.take(kThemeListMax)) {
    if (e is! Map) continue;
    final message = _text(e['message'], 200, empty: true) ?? '';
    final sha = e['sha256'], space = e['space'], id = e['id'], max = e['maxVersion'];
    final byFile = sha != null, byPack = space != null || id != null;
    if (byFile == byPack) continue;
    if (byFile) {
      if (sha is String && _sha256.hasMatch(sha.toLowerCase())) out.add(CatalogWithdrawnPack.file(sha.toLowerCase(), message: message));
      continue;
    }
    if (space is! String || !_packSpace.hasMatch(space) || id is! String || !_packId.hasMatch(id)) continue;
    if (max != null && (max is! int || max < 1)) continue;
    out.add(CatalogWithdrawnPack.pack(space, id, maxVersion: max as int?, message: message));
  }
  return out;
}

/// The entry of [list] that withdraws the pack stored as [storedId]
/// (`pack:<space>/<id>`) at [version] from the file [sha256]; null for none.
CatalogWithdrawnPack? withdrawnMatch(List<CatalogWithdrawnPack> list, {required String sha256, required String storedId, required int version}) {
  for (final w in list) {
    if (w.sha256 != null) {
      if (w.sha256 == sha256) return w;
    } else if (storedId == 'pack:${w.space}/${w.id}' && (w.maxVersion == null || version <= w.maxVersion!)) {
      return w;
    }
  }
  return null;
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

/// A [flagged] entry's `severity`: `remove` asks at every ride, anything
/// else (none, or a word a later build knows) is `warn`.
String flagSeverity(Map<String, Object?> e) => e['severity'] == 'remove' ? 'remove' : 'warn';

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
  // Shown only below this build: an app a newer OpenDash replaces (Brave by
  // Firefox Focus, 2026-12-15). A build older than this field ignores it
  // and keeps the app, which is what it is for.
  final before = e['beforeOpenDash'];
  if (before is int && build >= before) return false;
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
    final notices = doc['notices'], links = doc['links'];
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
      // Checked one at a time where they are read: a bad one never costs the file.
      notices: notices is List ? List.unmodifiable(notices) : const [],
      links: readLinks(links),
      companionPage: _page(links, 'companion'),
      projectPage: _page(links, 'project'),
      issuesPage: _page(links, 'issues'),
      updateSources: readUpdateSources(doc['updateSources']),
      themeSources: readThemeSources(doc['themeSources']),
      flaggedThemeSources: readFlaggedThemeSources(doc['flaggedThemeSources']),
      withdrawnPacks: readWithdrawnPacks(doc['withdrawnPacks']),
      parts: readParts(doc['parts']),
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


/// The project's own pages a build points riders to when the catalogue
/// names none: where new features, fixes and ride videos are posted.
const kDefaultFollowLinks = {
  'youtube': 'https://www.youtube.com/@PracticalOverkill',
  'instagram': 'https://www.instagram.com/practical.overkill',
};

/// The link names a build shows, in the order it shows them. Any other
/// name in the file is ignored. `telegram` is the project's community: it
/// comes first where it is named, and only the catalogue names it (a build
/// carries no address for it, so none shows until the list has one).
const kFollowLinkNames = ['telegram', 'youtube', 'instagram'];

/// The link that is the community, not a feed to follow.
const kCommunityLink = 'telegram';

/// [raw]'s known names whose value is an address [httpsAddress] accepts.
/// The names in `links` that are not places to follow but pages of the
/// project's own that the file may move: where the companion app is had, the
/// project's page, and where a report goes.
const kPageLinkNames = ['companion', 'project', 'issues'];

/// `links[name]` when it is an https address, else null.
String? _page(Object? links, String name) =>
    links is Map && links[name] is String && httpsAddress(links[name] as String) ? links[name] as String : null;

Map<String, String> readLinks(Object? raw) => {
      if (raw is Map)
        for (final name in kFollowLinkNames)
          if (raw[name] case final String url when httpsAddress(url)) name: url,
    };

/// A part of OpenDash that is an app of its own, beside OpenDash: installed
/// and kept current by the dashboard itself (and by the companion), never an
/// app in Apps. OpenDash Link, the engine of over-the-air updates, is one.
///
/// The catalogue names a part so that one a dashboard needs can reach a
/// scooter whose companion has never heard of it, and so its lowest OpenDash,
/// its releases or its withdrawal can change without a release of OpenDash.
/// What the dashboard does with an entry is its own to decide
/// (`lib/state/part_update.dart`): it installs only a part signed with
/// OpenDash's own key, whatever [signer] says, so the list can add a part but
/// cannot make a dashboard install someone else's app.
class CatalogPart {
  const CatalogPart({
    required this.id,
    required this.name,
    required this.package,
    required this.releasesRepo,
    required this.releaseFile,
    required this.signer,
    this.minOpenDash = 0,
    this.needs,
    this.why = '',
    this.withdrawn = false,
  });

  /// Stable, and what a dashboard knows a part by (`link`).
  final String id;

  /// As Android shows it ("OpenDash Link").
  final String name;
  final String package;

  /// `owner/repo` whose releases carry the part's APK, read through the
  /// update sources like OpenDash's own (GitHub, a mirror, a pinned source).
  final String releasesRepo;

  /// The release asset that describes a release (`link-release.json`): the
  /// fields of OpenDash's own release file.
  final String releaseFile;

  /// The SHA-256 of the certificate the part is signed with, lowercase hex.
  final String signer;

  /// The lowest OpenDash build that handles this part; 0 for any.
  final int minOpenDash;

  /// The feature the part belongs to, when it is wanted only while the rider
  /// has that feature on (`link`: over-the-air updates). Null: always wanted.
  /// A dashboard that does not know the name leaves the part alone.
  final String? needs;

  /// One line for the rider on what it is for, shown when it is first offered.
  final String why;

  /// No longer offered or updated; a copy on a scooter stays as it is.
  final bool withdrawn;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'package': package,
    'releasesRepo': releasesRepo,
    'releaseFile': releaseFile,
    'signer': signer,
    if (minOpenDash > 0) 'minOpenDash': minOpenDash,
    if (needs != null) 'needs': needs,
    if (why.isNotEmpty) 'why': why,
    if (withdrawn) 'withdrawn': true,
  };

  @override
  bool operator ==(Object other) =>
      other is CatalogPart &&
      other.id == id &&
      other.name == name &&
      other.package == package &&
      other.releasesRepo == releasesRepo &&
      other.releaseFile == releaseFile &&
      other.signer == signer &&
      other.minOpenDash == minOpenDash &&
      other.needs == needs &&
      other.why == why &&
      other.withdrawn == withdrawn;

  @override
  int get hashCode => Object.hash(id, name, package, releasesRepo, releaseFile, signer, minOpenDash, needs, why, withdrawn);
}

/// The longest [CatalogPart.why] and [CatalogPart.name]: they go on a card.
const kPartWhyMax = 90;
const kPartNameMax = 32;

final _partId = RegExp(r'^[a-z][a-z0-9-]{1,23}$');
final _partPackage = RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*){1,9}$');
final _partRepo = RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}$');
final _partFile = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}\.json$');
final _partSigner = RegExp(r'^[0-9a-f]{64}$');

/// One `parts` entry, or null when it does not read: every field checked, so
/// what reaches a dashboard can go into a request and onto a card as it is.
CatalogPart? readPart(Object? e) {
  if (e is! Map) return null;
  final id = e['id'], name = e['name'], package = e['package'], repo = e['releasesRepo'];
  final file = e['releaseFile'], signer = e['signer'];
  final min = e['minOpenDash'], needs = e['needs'], why = e['why'], withdrawn = e['withdrawn'];
  if (id is! String || !_partId.hasMatch(id)) return null;
  if (name is! String || name.trim().isEmpty || name.length > kPartNameMax || name.contains('\n')) return null;
  if (package is! String || package.length > 120 || !_partPackage.hasMatch(package)) return null;
  if (repo is! String || !_partRepo.hasMatch(repo) || repo.contains('..')) return null;
  if (file is! String || !_partFile.hasMatch(file)) return null;
  if (signer is! String || !_partSigner.hasMatch(signer)) return null;
  if (min != null && (min is! int || min < 0)) return null;
  if (needs != null && (needs is! String || !_partId.hasMatch(needs))) return null;
  if (why != null && (why is! String || why.length > kPartWhyMax || why.contains('\n'))) return null;
  if (withdrawn != null && withdrawn is! bool) return null;
  return CatalogPart(
    id: id,
    name: name,
    package: package,
    releasesRepo: repo,
    releaseFile: file,
    signer: signer,
    minOpenDash: (min as int?) ?? 0,
    needs: needs as String?,
    why: (why as String?) ?? '',
    withdrawn: withdrawn == true,
  );
}

/// The catalogue's `parts`, one at a time: an entry that does not read is
/// dropped, not the list, and a second entry with an id already seen is
/// dropped too. Anything that is not a list is no parts.
List<CatalogPart> readParts(Object? raw) {
  if (raw is! List) return const [];
  final out = <CatalogPart>[];
  for (final e in raw) {
    final part = readPart(e);
    if (part != null && !out.any((p) => p.id == part.id || p.package == part.package)) out.add(part);
  }
  return List.unmodifiable(out);
}

/// A GitHub-API-compatible base URL, https only. With [certSha256] the
/// server is trusted by that certificate alone (the SHA-256 of its DER,
/// lowercase hex): self-signed is fine and the address may be an IP literal.
/// Only the signed catalogue names such a source.
class UpdateSource {
  const UpdateSource(this.url, {this.certSha256});
  final String url;
  final String? certSha256;

  Object toJson() => certSha256 == null ? url : {'url': url, 'certSha256': certSha256};

  @override
  bool operator ==(Object other) => other is UpdateSource && other.url == url && other.certSha256 == certSha256;

  @override
  int get hashCode => Object.hash(url, certSha256);
}

/// The catalogue's `updateSources`: each an https address, or `{url,
/// certSha256}` for a server trusted by its certificate alone. Used only
/// when it is a non-empty list every entry of which reads; anything else
/// leaves the built-in list.
List<UpdateSource>? readUpdateSources(Object? raw) {
  if (raw is! List || raw.isEmpty) return null;
  final out = <UpdateSource>[];
  for (final e in raw) {
    final (url, pin) = switch (e) {
      final String u => (u, null),
      {'url': final String u, 'certSha256': final String c} when e.length == 2 => (u, c),
      {'url': final String u} when e.length == 1 => (u, null),
      _ => (null, null),
    };
    final u = url == null ? null : Uri.tryParse(url);
    if (u == null || u.scheme != 'https' || u.host.isEmpty || u.userInfo.isNotEmpty) return null;
    if (pin != null && !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(pin)) return null;
    out.add(UpdateSource(url!, certSha256: pin?.toLowerCase()));
  }
  return List.unmodifiable(out);
}

/// An https address a phone can open from a QR code: a host, no user or
/// password in it, no spaces, and short enough to scan from the dash.
bool httpsAddress(String url) {
  if (url.length > kNoticeUrlMax || url.contains(RegExp(r'\s'))) return false;
  final u = Uri.tryParse(url);
  return u != null && u.scheme == 'https' && u.host.isNotEmpty && u.userInfo.isEmpty;
}

/// The kinds of notice, highest priority first. A kind not here drops the
/// notice: an older build never shows a kind it was not written for.
const kNoticeKinds = ['critical', 'update', 'warning', 'support', 'info'];

/// Where a notice is shown: on the dashboard, in the companion phone app,
/// or both. `dash` when the file says nothing.
const kNoticeShow = ['dash', 'phone', 'both'];

/// The first OpenDash that reads `show` and `ifFlagged`. One before it
/// ignores both: it would put a phone notice on the dash, and an
/// `ifFlagged` one in front of every rider. So such a notice asks for at
/// least this version ([noticeAuthorProblems]), which those builds do read.
const kFirstNoticeShowVersion = '0.6.0-beta.7';

const kNoticeTitleMax = 60;
const kNoticeBodyMax = 280;
const kNoticeLabelMax = 24;
const kNoticeUrlMax = 300;

/// What a notice's button does: open OpenDash's own update screen, or show
/// an https address as a QR code (the scooter has no browser).
class NoticeAction {
  const NoticeAction({required this.type, required this.label, this.url});

  /// `update`, `link`, or `review` (Review and remove, on the app the
  /// notice's `ifFlagged` names).
  final String type;
  final String label;
  final String? url;
}

/// An https address drawn as a QR code on the notice card itself, with a
/// short line under it.
class NoticeQr {
  const NoticeQr({required this.url, required this.caption});

  final String url;
  final String caption;
}

/// What a notice's code says when the file gives no caption.
const kNoticeQrCaption = 'Scan with your phone';

/// An announcement from the project, as a build checked it ([readNotice]).
class CatalogNotice {
  const CatalogNotice({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.order,
    this.action,
    this.qr,
    this.minVersion,
    this.maxVersion,
    this.channels,
    this.generations,
    this.moveos,
    this.from,
    this.until,
    this.fixedIn,
    this.show = 'dash',
    this.ifFlagged,
  });

  final String id;
  final String kind;
  final String title;
  final String body;

  /// Its place in the file: a later one is newer.
  final int order;
  final NoticeAction? action;
  final NoticeQr? qr;

  /// The action button, unless it only opens the address [qr] already shows.
  NoticeAction? get button => action != null && action!.type == 'link' && action!.url == qr?.url ? null : action;

  /// The OpenDash versions it is for, both inclusive; null is any.
  final String? minVersion;
  final String? maxVersion;

  /// `stable` / `beta`, scooter generations (1, 2, 3) and MoveOS majors
  /// (4, 5) it is for; null is any.
  final List<String>? channels;
  final List<int>? generations;
  final List<int>? moveos;

  /// The first moment it may show, and the moment it stops (exclusive).
  final DateTime? from;
  final DateTime? until;

  /// `repeat: untilVersion`: it comes back at each stop until OpenDash is
  /// at least this version. Null for `once`, which never comes back.
  final String? fixedIn;

  bool get once => fixedIn == null;

  /// `dash`, `phone` or `both` ([kNoticeShow]).
  final String show;
  bool get onDash => show != 'phone';
  bool get onPhone => show != 'dash';

  /// The id of a `flagged` entry: the notice is only for a scooter that has
  /// an app matching it, and only while it does.
  final String? ifFlagged;

  /// Lower comes first.
  int get rank => kNoticeKinds.indexOf(kind);
}

final _noticeId = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');
final _version = RegExp(r'^\d+\.\d+\.\d+(?:-[0-9A-Za-z.]+)?$');
final _markup = RegExp(r'<[A-Za-z/!?]|&#?[A-Za-z0-9]+;');
// Control characters, zero-width and direction overrides: nothing a rider
// should see, and the last two can make text say something it does not.
final _hidden = RegExp('[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]');
final _date = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// [s] with nothing hidden in it, trimmed; line breaks kept only when
/// [lines] (a body), at most one blank line in a row.
String cleanNoticeText(String s, {bool lines = false}) {
  var t = s.replaceAll('\r', '').replaceAll(_hidden, '');
  t = lines ? t.replaceAll(RegExp(r'\n{3,}'), '\n\n') : t.replaceAll('\n', ' ');
  return t.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
}

/// The notice in [e], at [order] in the file, or why it is not one. Every
/// rule is a drop of this notice alone, never of the file. A `qr` that does
/// not read is left off a notice that does, named in [ignored].
({CatalogNotice? notice, String? reason, String? ignored}) readNotice(Object? e, int order) {
  ({CatalogNotice? notice, String? reason, String? ignored}) drop(String why) => (notice: null, reason: why, ignored: null);
  if (e is! Map) return drop('shape');
  final id = e['id'];
  if (id is! String || !_noticeId.hasMatch(id)) return drop('id');
  final kind = e['kind'];
  if (kind is! String || !kNoticeKinds.contains(kind)) return drop('kind');

  String? text(Object? v, int max, {bool lines = false}) {
    if (v is! String) return null;
    final t = cleanNoticeText(v, lines: lines);
    return t.isEmpty || t.runes.length > max ? null : t;
  }

  final title = text(e['title'], kNoticeTitleMax);
  if (title == null) return drop('title');
  final body = text(e['body'], kNoticeBodyMax, lines: true);
  if (body == null) return drop('body');
  if (_markup.hasMatch(title) || _markup.hasMatch(body)) return drop('markup');

  NoticeAction? action;
  final a = e['action'];
  if (a != null) {
    if (a is! Map) return drop('action');
    final label = text(a['label'], kNoticeLabelMax);
    if (label == null || _markup.hasMatch(label)) return drop('action');
    switch (a['type']) {
      case 'update':
        action = NoticeAction(type: 'update', label: label);
      case 'review':
        action = NoticeAction(type: 'review', label: label);
      case 'link':
        final url = a['url'];
        if (url is! String || !httpsAddress(url)) return drop('action');
        action = NoticeAction(type: 'link', label: label, url: url);
      default:
        return drop('action');
    }
  }

  NoticeQr? qr;
  String? ignored;
  final q = e['qr'];
  if (q != null) {
    final url = q is Map ? q['url'] : null;
    final caption = q is Map && q['caption'] != null ? text(q['caption'], kNoticeLabelMax) : kNoticeQrCaption;
    if (url is String && httpsAddress(url) && caption != null && !_markup.hasMatch(caption)) {
      qr = NoticeQr(url: url, caption: caption);
    } else {
      ignored = 'qr';
    }
  }

  String? version(String key) => e[key] is String && _version.hasMatch(e[key] as String) ? e[key] as String : null;
  for (final key in ['minVersion', 'maxVersion']) {
    if (e[key] != null && version(key) == null) return drop('version');
  }

  List<T>? list<T>(String key, bool Function(T) ok) {
    final v = e[key];
    if (v is! List || v.isEmpty || !v.every((x) => x is T && ok(x))) return null;
    return List<T>.unmodifiable(v.cast<T>());
  }

  final channels = list<String>('channels', (c) => c == 'stable' || c == 'beta');
  if (e['channels'] != null && channels == null) return drop('channels');
  final generations = list<int>('generations', (g) => g >= 1 && g <= 9);
  if (e['generations'] != null && generations == null) return drop('generations');
  final moveos = list<int>('moveos', (m) => m >= 1 && m <= 99);
  if (e['moveos'] != null && moveos == null) return drop('moveos');

  // A day alone is the whole of that day, on the scooter's own clock.
  DateTime? when(String key, {required bool end}) {
    final v = e[key];
    if (v is! String) return null;
    if (_date.hasMatch(v)) {
      final d = DateTime.tryParse(v);
      return d == null ? null : DateTime(d.year, d.month, d.day + (end ? 1 : 0));
    }
    final t = DateTime.tryParse(v);
    return t == null ? null : (end ? t.add(const Duration(milliseconds: 1)) : t);
  }

  final from = when('from', end: false), until = when('until', end: true);
  if ((e['from'] != null && from == null) || (e['until'] != null && until == null)) return drop('dates');
  if (from != null && until != null && !from.isBefore(until)) return drop('dates');

  final show = e['show'] ?? 'dash';
  if (show is! String || !kNoticeShow.contains(show)) return drop('show');
  final ifFlagged = e['ifFlagged'];
  if (ifFlagged != null && (ifFlagged is! String || !_noticeId.hasMatch(ifFlagged))) return drop('ifFlagged');
  // Review and remove needs an app to be about.
  if (action?.type == 'review' && ifFlagged == null) return drop('action');

  String? fixedIn;
  switch (e['repeat']) {
    case null || 'once':
      if (e['fixedIn'] != null) return drop('repeat');
    case 'untilVersion':
      fixedIn = version('fixedIn');
      if (fixedIn == null) return drop('repeat');
    default:
      return drop('repeat');
  }

  return (
    notice: CatalogNotice(
      id: id,
      kind: kind,
      title: title,
      body: body,
      order: order,
      action: action,
      qr: qr,
      minVersion: version('minVersion'),
      maxVersion: version('maxVersion'),
      channels: channels,
      generations: generations,
      moveos: moveos,
      from: from,
      until: until,
      fixedIn: fixedIn,
      show: show,
      ifFlagged: ifFlagged as String?,
    ),
    reason: null,
    ignored: ignored,
  );
}

/// Every notice in [raw] that reads, and the rest with why: `(id, reason)`,
/// the id only when it is one ([readNotice]'s rule), never the text. An id
/// used again is dropped after its first use. [ignored] is each notice
/// kept without a part that did not read: `(id, part)`.
({List<CatalogNotice> notices, List<(String?, String)> dropped, List<(String, String)> ignored}) readNotices(List<Object?> raw) {
  final notices = <CatalogNotice>[];
  final dropped = <(String?, String)>[];
  final ignored = <(String, String)>[];
  final ids = <String>{};
  for (final (i, e) in raw.indexed) {
    final r = readNotice(e, i);
    final id = e is Map && e['id'] is String && _noticeId.hasMatch(e['id'] as String) ? e['id'] as String : null;
    final n = r.notice;
    if (n == null) {
      dropped.add((id, r.reason!));
    } else if (!ids.add(n.id)) {
      dropped.add((id, 'duplicate'));
    } else {
      notices.add(n);
      if (r.ignored case final part?) ignored.add((n.id, part));
    }
  }
  return (notices: notices, dropped: dropped, ignored: ignored);
}

/// [v] (`X.Y.Z`, `X.Y.Z-alpha.N` or `X.Y.Z-beta.N`) as an OpenDash build
/// number (OpenDash's scripts/build-number.sh), so versions of OpenDash
/// compare as Android compares them; null for anything else.
int? openDashBuildOf(String v) {
  final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:-(alpha|beta)\.(\d+))?$').firstMatch(v);
  if (m == null) return null;
  final base = int.parse(m[1]!) * 1000000 + int.parse(m[2]!) * 10000 + int.parse(m[3]!) * 100;
  return switch (m[4]) {
    'alpha' => base - 99 + int.parse(m[5]!),
    'beta' => base - 50 + int.parse(m[5]!),
    _ => base,
  };
}

/// What a catalogue author must fix in [raw] notices before publishing,
/// empty when nothing: rules for the builds that cannot read a field. A
/// build before [kFirstNoticeShowVersion] ignores `show` and `ifFlagged`
/// but honours `minVersion`, so a `phone` notice and an `ifFlagged` one
/// carry a minVersion at least that (an `ifFlagged` one with a `review`
/// button is dropped by those builds anyway).
List<String> noticeAuthorProblems(List<Object?> raw) {
  final first = openDashBuildOf(kFirstNoticeShowVersion)!;
  final problems = <String>[];
  for (final (i, e) in raw.indexed) {
    final n = readNotice(e, i).notice;
    if (n == null) continue;
    final min = n.minVersion == null ? null : openDashBuildOf(n.minVersion!);
    final shielded = min != null && min >= first;
    if (n.show == 'phone' && !shielded) {
      problems.add('notice ${n.id}: "show": "phone" needs "minVersion": "$kFirstNoticeShowVersion" (or later), '
          'or OpenDash before it shows it on the dash');
    }
    if (n.ifFlagged != null && n.action?.type != 'review' && !shielded) {
      problems.add('notice ${n.id}: "ifFlagged" needs "minVersion": "$kFirstNoticeShowVersion" (or later) or a "review" button, '
          'or OpenDash before it shows it to every rider');
    }
  }
  return problems;
}
