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

    final installedOpenDash = CompanionCatalog.openDashBuild(prefs);

    final beta = prefs.betaUpdates ?? prefs.lastScooterBeta ?? false;
    // With nothing installed yet, the same notice brings back a rider who
    // left before installing: once per release, like an update.
    final od = await fetchLatest(client, repo: kOpenDashRepo, jsonAsset: 'opendash-release.json', beta: beta);
    final odNotice = decideNotice(
      latest: od is ReleaseFound ? od.release : null,
      installedBuild: installedOpenDash,
      skippedBuild: prefs.skippedOpenDash,
      lastNotifiedBuild: prefs.lastNotifiedOpenDash,
    );
    if (odNotice != null) {
      if (installedOpenDash > 0) {
        await notify('OpenDash ${odNotice.version} is available', 'Open the companion to update your scooter.');
      } else {
        await notify('OpenDash ${odNotice.version} is ready for your scooter', 'Open the companion to finish setting it up.');
      }
      await prefs.setLastNotifiedOpenDash(odNotice.build);
    }

    // A dev build (build 0) never offers itself an update.
    if (kCompanionBuild == 0) {
      await _announceNewApps(prefs, client, notify, catalogKey);
      return true;
    }

    final co = await fetchLatest(client, repo: kCompanionRepo, jsonAsset: 'companion-release.json', beta: beta);
    // A required update is announced even when the rider skipped it.
    final required = co is ReleaseFound && updateRequired(co.release, installedBuild: kCompanionBuild);
    final coNotice = decideNotice(
      latest: co is ReleaseFound ? co.release : null,
      installedBuild: kCompanionBuild,
      skippedBuild: required ? 0 : prefs.skippedCompanion,
      lastNotifiedBuild: prefs.lastNotifiedCompanion,
    );
    if (coNotice != null) {
      await notify('OpenDash Companion ${coNotice.version} is available',
          required ? 'This update is needed to keep using the companion.' : 'Open the companion to update it.');
      await prefs.setLastNotifiedCompanion(coNotice.build);
    }
    await _announceNewApps(prefs, client, notify, catalogKey);
    return true;
  } catch (_) {
    return false;
  }
}

/// Tells the rider of apps and themes OpenDash newly offers, once, in one
/// notice. Whatever goes wrong here must not touch the release notices, and
/// the items count as seen only after the rider was told.
Future<void> _announceNewApps(
  Prefs prefs,
  http.Client client,
  Future<void> Function(String title, String body) notify,
  String catalogKey,
) async {
  try {
    // The headless isolate has not loaded the list; it starts from the kept one.
    await CompanionCatalog.load(prefs, publicKey: catalogKey);
    await CompanionCatalog.refresh(prefs, client, publicKey: catalogKey);
    final beta = prefs.betaUpdates ?? prefs.lastScooterBeta ?? false;
    final (:names, :seen, :apps, :themes, :seedBuild) = CompanionCatalog.newItems(prefs, beta: beta);
    if (names.isNotEmpty) {
      final body = apps && themes
          ? 'On your scooter: Apps and Settings \u2192 Display.'
          : themes
              ? 'Try it in Settings \u2192 Display on your scooter.'
              : 'Install from Apps on your scooter.';
      await notify('New in OpenDash: ${names.join(', ')}', body);
    }
    await prefs.setSeenItemIds(seen);
    if (seedBuild != null) await prefs.setSeededAtBuild(seedBuild);
  } catch (_) {}
}
