import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../releases/release.dart';
import '../scooter/apps_sections.dart';
import '../scooter/catalog.dart';
import '../scooter/projection_setup.dart';
import 'official_build.dart';
import 'providers.dart';

/// The newest releases found of the catalogue apps the Apps tab shows, by
/// catalogue id. Each is looked up once per run (again on a pull to
/// refresh); a lookup that fails keeps what an earlier one found.
class CatalogReleases extends Notifier<Map<String, Release>> {
  @override
  Map<String, Release> build() => const {};

  final _asked = <String>{};
  final _busy = <String>{};
  final _foundAt = <String, DateTime>{};

  List<UpdateSource> get _sources => CompanionCatalog.current.updateSources ?? kBuiltInSources;

  /// Looks up each of [apps] not asked about yet in this run, or all of them
  /// when [again].
  Future<void> lookup(List<ProjectionApp> apps, {bool again = false}) async {
    if (!ref.read(catalogOffersProvider)) return;
    final todo = [
      for (final a in apps)
        if (!_busy.contains(a.id) && (again || !_asked.contains(a.id))) a,
    ];
    if (todo.isEmpty) return;
    _asked.addAll(todo.map((a) => a.id));
    _busy.addAll(todo.map((a) => a.id));
    final client = ref.read(httpProvider);
    final found = <String, Release>{};
    try {
      await Future.wait([
        for (final a in todo)
          findRelease(client, a, _sources).then((r) {
            if (r != null) found[a.id] = r;
          }),
      ]);
    } finally {
      _busy.removeAll(todo.map((a) => a.id));
    }
    if (!ref.mounted) return;
    final now = DateTime.now();
    for (final id in found.keys) {
      _foundAt[id] = now;
    }
    if (found.isNotEmpty) state = {...state, ...found};
    final missing = [for (final a in todo) if (!found.containsKey(a.id)) a.id];
    ref.read(appLogProvider).add('apps: releases found for ${found.length} of ${todo.length}'
        '${missing.isEmpty ? '' : ', none for ${missing.join(', ')}'}');
  }

  /// For an install on a scooter that supports [abis]: [app]'s newest
  /// release, asked again when its build for one of them differs from the
  /// one found or the one found is older than [kReleaseFreshFor]; null to
  /// install the one found.
  Future<Release?> recheck(ProjectionApp app, List<String> abis) async {
    final ownBuild = abis.any(app.abiAssets.containsKey);
    if (!ownBuild && !releaseStale(_foundAt[app.id], DateTime.now())) return null;
    final r = await findRelease(ref.read(httpProvider), app, _sources, abis: abis);
    if (r != null && !ownBuild && ref.mounted) {
      _foundAt[app.id] = DateTime.now();
      state = {...state, app.id: r};
    }
    return r;
  }
}

final catalogReleasesProvider = NotifierProvider<CatalogReleases, Map<String, Release>>(CatalogReleases.new);

/// The OpenDash build the catalogue's offers are judged by: the newest of
/// the scooter connected and those seen before. A phone that has seen no
/// scooter yet browses as if it had the newest OpenDash release, which is
/// what it would install: otherwise every app that needs a newer OpenDash
/// (OpenAuto, OpenPlay, Firefox Focus, the how-to guides) is hidden.
int appsOpenDashBuild(Ref ref) {
  final status = ref.watch(connectionProvider).status;
  final seen = max(CompanionCatalog.openDashBuild(ref.read(prefsProvider)), status?.trustedBuild ?? 0);
  if (seen > 0 || status != null) return seen;
  final release = ref.watch(openDashReleaseProvider).value;
  return release is ReleaseFound ? release.release.build : 0;
}

/// What the Apps tab shows now.
final appsSectionsProvider = Provider<AppsSections>((ref) {
  final status = ref.watch(connectionProvider).status;
  final installed = status != null && status.isOlaHeadUnit ? status.otherApps : null;
  return buildAppsSections(
    offered: CompanionCatalog.offeredApps(appsOpenDashBuild(ref), beta: ref.watch(betaChannelProvider)),
    entries: CompanionCatalog.entries,
    installed: installed,
    found: ref.watch(catalogReleasesProvider),
    offers: ref.watch(catalogOffersProvider),
  );
});

/// The catalogue apps whose releases the Apps tab wants: those it offers,
/// and those on the scooter it could update.
List<ProjectionApp> appsToLookUp(AppsSections s) => [
  for (final a in [...s.fromOpenDash, ...s.more]) ?a.installable,
  ...installedToLookUp(s),
];

/// The apps on the scooter whose updates are looked for.
List<ProjectionApp> installedToLookUp(AppsSections s) => [
  for (final a in s.onScooter)
    if (CompanionCatalog.entries[a.package] case final e?) ?CatalogApp(e).installable,
];

/// Asks the home screen to show the Apps tab: from the scooter screen's
/// card, a notice's Review, or anything else that links there.
class AppsTabRequest extends Notifier<int> {
  @override
  int build() => 0;

  void open() => state++;
}

final appsTabRequestProvider = NotifierProvider<AppsTabRequest, int>(AppsTabRequest.new);
