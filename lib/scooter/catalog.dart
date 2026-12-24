import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../releases/release.dart' show kBuiltInSources, kUserAgent, pinnedClient;
import '../state/prefs.dart';
import '../store/catalog_theme_keys.dart';
import 'catalog_bundled.g.dart';
import 'catalog_format.dart';
import 'known_apps.dart';

/// OpenDash's app list, the same signed file OpenDash reads, under the
/// same rules: the copy built in, replaced by a fetched one only when it is
/// signed with [kCatalogPublicKey] and not older than the copy in use.
abstract final class CompanionCatalog {
  static CatalogDoc _bundled = parseCatalog(kBundledCatalogJson)!;
  static String _bundledJson = kBundledCatalogJson;
  static CatalogThemeKeys _themeKeys = CatalogThemeKeys.parse(kBundledCatalogJson);

  /// The theme store's keys of the list in use: recommended and flagged
  /// sources, withdrawn packs.
  static CatalogThemeKeys get themeKeys => _themeKeys;

  /// The verified fetched copy in use, null while the bundled one is.
  static CatalogDoc? _held;

  /// The usable entries of the list in use, by package, as written.
  static Map<String, Map<String, Object?>> _entries = _entriesOf(_bundled);
  static Map<String, KnownApp> _byPackage = _known(_entries, const {});
  static bool _busy = false;

  /// The list in use, the bundled one until a fetched one is taken.
  static CatalogDoc get current => _held ?? _bundled;

  /// The apps riders are warned about, from the list in use ([flaggedFor]).
  static List<Map<String, Object?>> get flagged => current.flagged;

  static List<Map<String, Object?>> _themes = _themesOf(_bundled);

  /// The theme entries of the list in use that this build can read, in
  /// order, whatever their state: the bundled ones when it has none. Which
  /// to offer is [visibleOn]'s to say.
  static List<Map<String, Object?>> get themes => _themes;

  /// [doc]'s readable themes, else the bundled copy's. Classic, the theme
  /// every OpenDash falls back to, is always among them.
  static List<Map<String, Object?>> _themesOf(CatalogDoc doc) {
    bool usable(Map<String, Object?> t) => t['name'] is String && channelOk(t);
    var themes = [for (final t in doc.themes) if (usable(t)) t];
    if (themes.isEmpty && doc != _bundled) themes = [for (final t in _bundled.themes) if (usable(t)) t];
    if (!themes.any((t) => t['id'] == 'classic')) {
      themes = [..._bundled.themes.where((t) => t['id'] == 'classic'), ...themes];
    }
    return List.unmodifiable(themes);
  }

  /// The newest build among the scooters seen, 0 if none yet.
  static int openDashBuild(Prefs prefs) => prefs.recents.fold(0, (a, r) => max(a, r.build ?? 0));

  /// On a first run, takes the items on offer as already seen, so nothing
  /// is announced that the rider was never without.
  static Future<void> seedSeen(Prefs prefs, {bool beta = false}) async {
    if (!_seeding(prefs)) return;
    final r = newItems(prefs, beta: beta);
    await prefs.setSeenItemIds(r.seen);
    await prefs.setSeededAtBuild(r.seedBuild!);
  }

  /// Whether the seen set is to be taken from what is on offer, not
  /// announced: on a first run, and while the only build known is 0, since
  /// a scooter shows more than that, all of which it always had.
  static bool _seeding(Prefs prefs) => prefs.seenItemIds == null || prefs.seededAtBuild == 0;

  /// The names of the items new since last looked at (apps by tile name,
  /// then themes as "Name theme"), the ids to keep as seen once they are
  /// announced, and whether any are apps or themes. Visibility is that of
  /// a rider on [beta]'s channel and the newest OpenDash seen. No names on
  /// a first run, and while no scooter's build is known, which only seed; themes alone are seeded silently the
  /// first time after an older build kept apps only.
  static ({List<String> names, List<String> seen, bool apps, bool themes, int? seedBuild}) newItems(Prefs prefs, {bool beta = false}) {
    final seen = prefs.seenItemIds;
    final build = openDashBuild(prefs);
    final known = _seeding(prefs) ? null : seen?.toSet();
    final apps = [
      for (final e in _visible(current, build, beta))
        if (known != null && !known.contains(e['id'])) e,
    ];
    final visibleThemes = _visibleThemes(build, beta);
    final themes = [
      for (final t in visibleThemes)
        if (known != null && !prefs.seenItemsNeedThemes && !known.contains('theme:${t['id']}')) t,
    ];
    return (
      names: [
        for (final e in apps) e['name']! as String,
        for (final t in themes) '${t['name']} theme',
      ],
      seen: {
        ...?seen,
        for (final e in _visible(current, build, beta)) e['id']! as String,
        for (final t in visibleThemes) 'theme:${t['id']}',
      }.toList(),
      apps: apps.isNotEmpty,
      themes: themes.isNotEmpty,
      seedBuild: _seeding(prefs) ? build : null,
    );
  }

  /// The themes a rider on [beta]'s channel can pick on an OpenDash of
  /// [openDashBuild], Classic aside. Every theme but Classic asks for a
  /// minimum build, so with no scooter seen (0) none is offered; Apex, built
  /// in from 40000, is offered from there, as that build shows it.
  static List<Map<String, Object?>> _visibleThemes(int openDashBuild, bool beta) => [
    for (final t in _themes)
      if (t['id'] != 'classic' && visibleOn(t, beta: beta, build: openDashBuild)) t,
  ];

  /// The entries of [doc] a rider on [beta]'s channel can install on an
  /// OpenDash of [openDashBuild]; with 0, only those that ask for no minimum
  /// and that every OpenDash has.
  static List<Map<String, Object?>> _visible(CatalogDoc doc, int openDashBuild, bool beta) => [
    for (final e in doc.apps)
      if (_usable(e) && visibleOn({...e, 'minOpenDash': _minOpenDash(e)}, beta: beta, build: openDashBuild)) e,
  ];

  /// The apps an OpenDash older than [kFirstCatalogBuild] offers: those it
  /// carries in its code, less OTA Shield, which it hides.
  static final _offeredBeforeTheList = kLegacyCatalogIds.difference({'ota-shield'});

  /// The lowest OpenDash build that shows [e]. One that does not read the
  /// list shows none of what it adds, nor an app it hides.
  static int _minOpenDash(Map<String, Object?> e) {
    final min = (e['minOpenDash'] as int?) ?? 0;
    return _offeredBeforeTheList.contains(e['id']) ? min : max(min, kFirstCatalogBuild);
  }

  /// The apps OpenDash offers, then those it dropped that were seen
  /// installed, hidden.
  static Map<String, KnownApp> get byPackage => _byPackage;

  /// The entries of the list in use a rider on [beta]'s channel is offered
  /// on an OpenDash of [openDashBuild], in list order, as OpenDash's Apps
  /// shows them.
  static List<Map<String, Object?>> offeredApps(int openDashBuild, {bool beta = false}) => _visible(current, openDashBuild, beta);

  /// The usable entries of the list in use, hidden ones included, by package.
  static Map<String, Map<String, Object?>> get entries => _entries;

  /// Takes the kept copy if it still verifies and is not older than the
  /// bundled one; else the bundled one.
  static Future<void> load(Prefs prefs, {String publicKey = kCatalogPublicKey}) async {
    _use(prefs, await _kept(prefs, publicKey));
  }

  static Future<CatalogDoc?> _kept(Prefs prefs, String key) async {
    final json = prefs.catalogJson, sig = prefs.catalogSig;
    if (json == null || sig == null || key.isEmpty) return null;
    final doc = parseCatalog(json);
    if (doc == null || !notOlder(doc, _bundled.issued)) return null;
    return await verifyCatalog(utf8.encode(json), sig, key) ? doc : null;
  }

  /// Fetches the list once and takes it if it is signed and not older than
  /// the copy in use. Returns it then, else null.
  static Future<CatalogDoc?> refresh(
    Prefs prefs,
    http.Client client, {
    String publicKey = kCatalogPublicKey,
    http.Client Function(String certSha256) pinned = pinnedClient,
  }) async {
    // A build given no key keeps to the copy it carries.
    if (publicKey.isEmpty || _busy) return null;
    _busy = true;
    try {
      for (final (url, pin) in catalogLocations(current.updateSources)) {
        final c = pin == null ? client : pinned(pin);
        try {
          final (answered, doc) = await _refresh(prefs, c, publicKey, url, primary: url == kCatalogUrl);
          if (answered) return doc;
        } finally {
          if (pin != null) c.close();
        }
      }
      return null;
    } finally {
      _busy = false;
    }
  }

  /// Where the signed list is fetched from, in order: its own address, then
  /// each update source that mirrors GitHub under `/gh` (the built-in ones,
  /// then those the list in use names), at `/catalog/v1/catalog.json` on
  /// the same server and with the same trust. A list fetched now does not
  /// add places to fetch it from until the next time.
  static List<(String, String?)> catalogLocations(List<UpdateSource>? fromCatalogue) {
    final out = <(String, String?)>[(kCatalogUrl, null)];
    for (final s in [...kBuiltInSources, ...?fromCatalogue]) {
      final u = Uri.tryParse(s.url);
      if (u == null || !u.path.endsWith('/gh')) continue;
      final at = (u.replace(path: '/catalog/v1/catalog.json', query: null, fragment: null).toString(), s.certSha256);
      if (!out.contains(at)) out.add(at);
    }
    return out;
  }

  /// Whether [url] answered for good (a copy taken, or a 304 for the one
  /// kept), and the copy taken. Anything else passes to the next place.
  static Future<(bool, CatalogDoc?)> _refresh(Prefs prefs, http.Client client, String key, String url, {required bool primary}) async {
    // The ETag stands for the kept copy only while that copy is in use. One
    // that no longer verifies would otherwise get a 304 for the same bytes,
    // and the bundled copy forever. Only the list's own address had it.
    final file = await _get(client, url, _held == null || !primary ? null : prefs.catalogEtag);
    if (file?.statusCode == 304) return (true, null);
    if (file == null || file.statusCode != 200) return (false, null);
    final sigFile = await _get(client, '$url.sig', null);
    if (sigFile == null || sigFile.statusCode != 200) return (false, null);
    final String body, sig;
    try {
      body = utf8.decode(file.bodyBytes);
      sig = utf8.decode(sigFile.bodyBytes);
    } on FormatException {
      return (false, null);
    }
    final doc = parseCatalog(body);
    if (doc == null) return (false, null);
    if (!await verifyCatalog(file.bodyBytes, sig, key)) return (false, null);
    if (!notOlder(doc, max(_held?.issued ?? 0, _bundled.issued))) return (false, null);
    // The ETag last: a copy half stored must not be pinned by a 304.
    await prefs.setCatalogJson(body);
    await prefs.setCatalogSig(sig);
    await prefs.setCatalogEtag(primary ? file.headers['etag'] : null);
    _use(prefs, doc);
    return (true, doc);
  }

  static Future<http.Response?> _get(http.Client client, String url, String? etag) async {
    try {
      return await client.get(Uri.parse(url), headers: {
        'User-Agent': kUserAgent,
        'If-None-Match': ?etag,
      }).timeout(const Duration(seconds: 20));
    } catch (_) {
      return null;
    }
  }

  /// Keeps the list's entries of [installed] packages, so an app OpenDash
  /// later drops is still named, and checked, for whoever has it.
  static Future<void> remember(Prefs prefs, Iterable<String> installed) async {
    final kept = prefs.rememberedApps;
    var changed = false;
    for (final pkg in installed) {
      final e = _entries[pkg];
      if (e != null && jsonEncode(kept[pkg]) != jsonEncode(e)) {
        kept[pkg] = e;
        changed = true;
      }
    }
    if (!changed) return;
    await prefs.setRememberedApps(kept);
    // A list taken while this was writing was built without these.
    _byPackage = _known(_entries, kept);
  }

  static void _use(Prefs prefs, CatalogDoc? doc) {
    _held = doc;
    _themeKeys = CatalogThemeKeys.parse(doc == null ? _bundledJson : prefs.catalogJson);
    _themes = _themesOf(doc ?? _bundled);
    _entries = _entriesOf(doc ?? _bundled);
    _byPackage = _known(_entries, prefs.rememberedApps);
  }

  /// [doc]'s entries this build can use, then those the code reads by id
  /// that it left out, from the bundled copy and hidden: a list may hide
  /// them, not take them away.
  static Map<String, Map<String, Object?>> _entriesOf(CatalogDoc doc) {
    final entries = <String, Map<String, Object?>>{};
    for (final e in doc.apps) {
      if (_usable(e)) entries[e['package']! as String] = e;
    }
    final ids = {for (final e in doc.apps) e['id']};
    for (final e in _bundled.apps) {
      if (kRequiredCatalogIds.contains(e['id']) && !ids.contains(e['id']) && _usable(e)) {
        entries.putIfAbsent(e['package']! as String, () => {...e, 'hidden': true});
      }
    }
    return entries;
  }

  /// Whether [e] reads as an entry, on a channel builds know, and is not a
  /// system app, which only OpenDash itself may list. One that fails is
  /// dropped on its own, as OpenDash drops it.
  static bool _usable(Map<String, Object?> e) {
    final id = e['id'];
    if (id == 'android-settings' || id == 'stock-dashboard' || e['systemApp'] == true) return false;
    if (e['package'] is! String || !channelOk(e)) return false;
    try {
      KnownApp.fromJson(e);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Map<String, KnownApp> _known(
    Map<String, Map<String, Object?>> entries,
    Map<String, Map<String, Object?>> remembered,
  ) {
    final known = {for (final MapEntry(:key, :value) in entries.entries) key: KnownApp.fromJson(value)};
    for (final MapEntry(:key, :value) in remembered.entries) {
      if (!known.containsKey(key) && value['package'] == key && _usable(value)) {
        known[key] = KnownApp.fromJson({...value, 'hidden': true});
      }
    }
    return Map.unmodifiable(known);
  }

  /// A debug build's own catalogue in place of the one built in; nothing in
  /// a release, where [kDebugMode] is a constant false.
  static void debugUseBundled(String json) {
    if (kDebugMode) useBundledForTest(json);
  }

  @visibleForTesting
  static void useBundledForTest(String json) {
    _bundled = parseCatalog(json)!;
    _bundledJson = json;
    resetForTest();
  }

  @visibleForTesting
  static void resetForTest() {
    _held = null;
    _busy = false;
    _themes = _themesOf(_bundled);
    _entries = _entriesOf(_bundled);
    _byPackage = _known(_entries, const {});
    _themeKeys = CatalogThemeKeys.parse(_bundledJson);
  }
}

/// The ids of apps in [doc] visible to [beta]'s channel on [openDashBuild] that are not in
/// [seen]. With [seen] null (never run) none: the caller saves what is
/// there instead.
Set<String> newAppIds(List<String>? seen, CatalogDoc doc, int openDashBuild, {bool beta = false}) {
  if (seen == null) return {};
  final known = seen.toSet();
  return {
    for (final e in CompanionCatalog._visible(doc, openDashBuild, beta))
      if (!known.contains(e['id'])) e['id']! as String,
  };
}
