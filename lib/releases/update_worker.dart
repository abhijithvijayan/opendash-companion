import 'package:http/http.dart' as http;

import '../state/prefs.dart';
import '../scooter/catalog.dart';
import '../scooter/catalog_format.dart';
import '../scooter/ids.dart';
import 'notify.dart';
import '../scooter/notices.dart';
import '../state/notices.dart' show noticeScooter;
import 'release.dart';
import '../store/store_book.dart';
import '../store/theme_updates.dart';

/// Headless update check: fetch both apps' releases (on the beta channel
/// when the rider turned it on here), notify about anything new, and
/// remember what was announced. Then [deliver] gets the newest OpenDash
/// found, if any, to take it to the scooter. Plugins and the client are
/// injected.
Future<bool> runUpdateCheck({
  required Prefs prefs,
  required http.Client client,
  required Future<void> Function(String title, String body) notify,
  Future<void> Function(String id, String title, String body)? notifyNotice,
  DateTime Function() now = DateTime.now,
  String catalogKey = kCatalogPublicKey,
  Future<void> Function(Release? latest)? deliver,
  bool catalogOffers = true,
}) async {
  try {
    if (!prefs.notifyUpdates) return true;

    // The kept catalogue may name other release sources.
    try {
      await CompanionCatalog.load(prefs, publicKey: catalogKey);
    } catch (_) {}
    final installedOpenDash = CompanionCatalog.openDashBuild(prefs);

    final beta = prefs.betaUpdates ?? prefs.lastScooterBeta ?? false;
    // With nothing installed yet, the same notice brings back a rider who
    // left before installing: once per release, like an update.
    final od = await checkRelease(prefs, client, repo: kOpenDashRepo, jsonAsset: 'opendash-release.json', beta: beta);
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
      await _announceNewApps(prefs, client, notify, catalogKey, announce: catalogOffers);
      if (notifyNotice != null) await notifyNotices(prefs, notifyNotice, now());
      await _themeUpdates(prefs, client, notify);
      await deliver?.call(od is ReleaseFound ? od.release : null);
      return true;
    }

    final co = await checkRelease(prefs, client, repo: kCompanionRepo, jsonAsset: 'companion-release.json', beta: beta);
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
    await _announceNewApps(prefs, client, notify, catalogKey, announce: catalogOffers);
    if (notifyNotice != null) await notifyNotices(prefs, notifyNotice, now());
    await _themeUpdates(prefs, client, notify);
    await deliver?.call(od is ReleaseFound ? od.release : null);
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
  String catalogKey, {
  bool announce = true,
}) async {
  try {
    // The headless isolate has not loaded the list; it starts from the kept one.
    await CompanionCatalog.load(prefs, publicKey: catalogKey);
    await CompanionCatalog.refresh(prefs, client, publicKey: catalogKey);
    final beta = prefs.betaUpdates ?? prefs.lastScooterBeta ?? false;
    final (:names, :seen, :apps, :themes, :seedBuild) = CompanionCatalog.newItems(prefs, beta: beta);
    // An unofficial build offers none of them: they still count as seen.
    if (announce && names.isNotEmpty) {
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

/// New versions of themes this app sent, from the rider's sources, told
/// once each. Whatever goes wrong here touches nothing else.
Future<void> _themeUpdates(Prefs prefs, http.Client client, Future<void> Function(String title, String body) notify) async {
  try {
    await announceThemeUpdates(StoreBook(prefs), client, CompanionCatalog.themeKeys, notify);
  } catch (_) {}
}

/// One catalogue notice for the phone as a notification, if one is due
/// ([noticeToNotify]): each at most once ever, one a day at most. The
/// catalogue is the one [_announceNewApps] just loaded. An `ifFlagged`
/// notice never goes out from here: what is on the scooter is known only
/// while connected.
Future<void> notifyNotices(Prefs prefs, Future<void> Function(String id, String title, String body) notify, DateTime now) async {
  try {
    final all = readNotices(CompanionCatalog.current.notices).notices;
    final scooter = noticeScooter(prefs, null);
    final beta = prefs.betaUpdates ?? prefs.lastScooterBeta ?? false;
    final queue = phoneNoticeQueue(
      all,
      handled: prefs.noticesHandled.toSet(),
      applies: (n) => phoneNoticeApplies(n, now: now, scooter: scooter, beta: beta),
    );
    final n = noticeToNotify(queue, told: prefs.noticesTold.toSet(), lastAt: prefs.noticeNotifiedAt, now: now);
    if (n == null) return;
    await notify(n.id, n.title, n.body);
    final told = [...prefs.noticesTold, n.id];
    await prefs.setNoticesTold(told.length > kNoticesKept ? told.sublist(told.length - kNoticesKept) : told);
    await prefs.setNoticeNotifiedAt(now);
  } catch (_) {}
}
