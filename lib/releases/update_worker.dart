import 'package:http/http.dart' as http;

import '../state/prefs.dart';
import '../scooter/catalog.dart';
import '../scooter/catalog_format.dart';
import '../scooter/ids.dart';
import 'notify.dart';
import 'release.dart';

/// Headless update check: fetch both apps' releases (on the beta channel
/// when the rider turned it on here), notify about anything new, and
/// remember what was announced. Plugins and the client are injected.
Future<bool> runUpdateCheck({
  required Prefs prefs,
  required http.Client client,
  required Future<void> Function(String title, String body) notify,
  String catalogKey = kCatalogPublicKey,
}) async {
  try {
    if (!prefs.notifyUpdates) return true;

    final builds = [for (final r in prefs.recents) r.build ?? 0];
    final installedOpenDash = builds.isEmpty ? 0 : builds.reduce((a, b) => a > b ? a : b);

    final beta = prefs.betaUpdates ?? false;
    final od = await fetchLatest(client, repo: kOpenDashRepo, jsonAsset: 'opendash-release.json', beta: beta);
    final odNotice = decideNotice(
      latest: od is ReleaseFound ? od.release : null,
      installedBuild: installedOpenDash,
      skippedBuild: prefs.skippedOpenDash,
      lastNotifiedBuild: prefs.lastNotifiedOpenDash,
    );
    if (odNotice != null) {
      await notify('OpenDash ${odNotice.version} is available', 'Open the companion to update your scooter.');
      await prefs.setLastNotifiedOpenDash(odNotice.build);
    }

    // The headless isolate has not loaded the list; it starts from the kept one.
    await CompanionCatalog.load(prefs, publicKey: catalogKey);
    await CompanionCatalog.refresh(prefs, client, publicKey: catalogKey);
    final firstRun = prefs.seenAppIds == null;
    final added = await CompanionCatalog.takeNewApps(prefs);
    if (!firstRun && added.isNotEmpty) {
      await notify('New in OpenDash: ${added.join(', ')}', 'Install from Apps on your scooter.');
    }

    // A dev build (build 0) never offers itself an update.
    if (kCompanionBuild == 0) return true;

    final co = await fetchLatest(client, repo: kCompanionRepo, jsonAsset: 'companion-release.json', beta: beta);
    final coNotice = decideNotice(
      latest: co is ReleaseFound ? co.release : null,
      installedBuild: kCompanionBuild,
      skippedBuild: prefs.skippedCompanion,
      lastNotifiedBuild: prefs.lastNotifiedCompanion,
    );
    if (coNotice != null) {
      await notify('OpenDash Companion ${coNotice.version} is available', 'Open the companion to update it.');
      await prefs.setLastNotifiedCompanion(coNotice.build);
    }
    return true;
  } catch (_) {
    return false;
  }
}
