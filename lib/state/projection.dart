import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../releases/release.dart';
import '../scooter/catalog.dart';
import '../scooter/operations.dart';
import '../scooter/projection_setup.dart';
import 'official_build.dart';
import 'providers.dart';

/// An operation that puts OpenDash on the scooter (from GitHub or a file),
/// after which the projection step may follow. A send to the inbox does not.
bool installsOpenDash(bool remindsOfUpdates, List<OpStep> steps) =>
    remindsOfUpdates && steps.any((s) => s.id == 'install');

/// The releases of OpenAuto and OpenPlay found, by catalogue id; null until
/// looked up. Looked up again while each OpenDash install runs ([prepare]),
/// so the step is ready, or known to have nothing, by the time it is done.
class ProjectionReleases extends Notifier<Map<String, Release>?> {
  @override
  Map<String, Release>? build() => null;

  bool _busy = false;

  /// When the releases in [state] were found.
  DateTime? foundAt;

  /// Starts a fresh lookup, whose answer replaces the last one (one that
  /// finds nothing at all keeps it), unless the
  /// rider has answered, one is running, or this build may not offer the
  /// list's apps.
  Future<void> prepare() async {
    if (!ref.read(catalogOffersProvider) || _busy || ref.read(prefsProvider).projectionAsked) return;
    final apps = projectionApps(CompanionCatalog.current.apps);
    if (apps.isEmpty) return;
    _busy = true;
    try {
      final client = ref.read(httpProvider);
      final sources = CompanionCatalog.current.updateSources ?? kBuiltInSources;
      final found = <String, Release>{};
      await Future.wait([
        for (final a in apps)
          findRelease(client, a, sources).then((r) {
            if (r != null) found[a.id] = r;
          }),
      ]);
      if (!ref.mounted) return;
      final earlier = state;
      // A lookup that found nothing at all (no network, every source down)
      // keeps what an earlier one found: those can still be installed, and
      // are asked for again right before their download.
      if (found.isEmpty && earlier != null && earlier.isNotEmpty) {
        ref.read(appLogProvider).add('projection setup: releases found for none, kept ${earlier.keys.join(', ')}');
        return;
      }
      state = found;
      foundAt = DateTime.now();
      ref.read(appLogProvider).add('projection setup: releases found for ${found.isEmpty ? 'none' : found.keys.join(', ')}');
    } finally {
      _busy = false;
    }
  }

  /// For the install: [app]'s newest release, asked again when the one found
  /// is older than [kReleaseFreshFor] (a newer one may be out since), else
  /// null to install the one found.
  Future<Release?> recheck(ProjectionApp app) async {
    if (!releaseStale(foundAt, DateTime.now())) return null;
    final r = await findRelease(ref.read(httpProvider), app, CompanionCatalog.current.updateSources ?? kBuiltInSources);
    if (r != null && ref.mounted && r.version != state?[app.id]?.version) {
      ref.read(appLogProvider).add('projection setup: ${app.id} ${r.version} found at the install');
    }
    return r;
  }
}

final projectionReleasesProvider = NotifierProvider<ProjectionReleases, Map<String, Release>?>(ProjectionReleases.new);

/// The step to show now, or null to go on without it.
ProjectionOffer? projectionOfferFor(WidgetRef ref) => !ref.read(catalogOffersProvider) ? null : projectionOffer(
  found: ref.read(projectionReleasesProvider),
  status: ref.read(connectionProvider).status,
  asked: ref.read(prefsProvider).projectionAsked,
);

/// [decideOffer] for the catalogue in use, the releases [found] and what
/// the scooter has ([status]).
ProjectionOffer? projectionOffer({required Map<String, Release>? found, required ScooterStatus? status, required bool asked}) {
  if (found == null || found.isEmpty) return null;
  final catalogue = CompanionCatalog.current.apps;
  final others = status?.otherApps ?? const <OtherApp>[];
  return decideOffer(
    asked: asked,
    apps: projectionApps(catalogue),
    found: found,
    installed: {for (final a in others) a.package: a.signer},
    old: oldCopies(catalogue, {for (final a in others) a.package}),
  );
}
