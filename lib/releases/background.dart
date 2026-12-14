import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../adb/adb.dart';
import '../adb/adb_api.g.dart';
import '../discovery/device.dart';
import '../flows.dart';
import '../scooter/apk_signer.dart';
import '../scooter/catalog.dart';
import '../scooter/ids.dart';
import '../scooter/operations.dart';
import '../scooter/parse.dart';
import '../state/prefs.dart';
import 'lan_offer.dart';
import 'release.dart';
import 'verify.dart';

/// Whether OpenDash, by its `accepts.json`, takes [r] without its rider
/// asking: it updates by itself, [r] is newer than [installed] (null: not
/// to be believed), skipped on neither side, not already staged, and a
/// pre-release only for an OpenDash on the beta channel. The foreground
/// auto-send and the background send both go by this.
bool acceptsUnasked(Release r, OpenDashAccepts? a, {required int? installed, required int companionSkipped, int? staged}) {
  if (a == null || !a.auto || installed == null) return false;
  if (r.build <= installed) return false;
  if (r.prerelease && a.beta != true) return false;
  if (r.build == a.skipped || r.build == companionSkipped) return false;
  return staged != r.build;
}

/// Whether the background run downloads [r]: only on a network that costs
/// nothing ([unmetered]), only once a scooter has been seen with OpenDash
/// ([seenBuild], the newest build seen), only a build newer than that and
/// than the one already kept, and never one skipped here.
bool shouldFetchInBackground(Release r, {required bool unmetered, required int seenBuild, required int skipped, int? heldBuild}) {
  if (!unmetered || seenBuild <= 0) return false;
  if (r.build <= seenBuild || r.build == skipped) return false;
  return heldBuild == null || r.build > heldBuild;
}

typedef HeldBuild = ({Release release, File apk});

/// The verified OpenDash kept for the scooter, while its file is there.
HeldBuild? heldBuild(Prefs prefs) {
  final m = prefs.heldOpenDash;
  if (m == null) return null;
  if (m case {'version': String v, 'build': int b, 'apk': String name, 'sha256': String sha, 'path': String path}) {
    final apk = File(path);
    if (!apk.existsSync()) return null;
    return (
      release: Release(
        version: v,
        build: b,
        sha256: sha,
        apkUrl: '',
        apkName: name,
        notes: m['notes'] is String ? m['notes'] as String : '',
        published: m['published'] is String ? m['published'] as String : '',
        prerelease: m['prerelease'] == true,
      ),
      apk: apk,
    );
  }
  return null;
}

/// Lets go of [held], its file with it, once a newer release [latest] has
/// passed it; with [unlessNewest] (the background run, which looks on the
/// channel it downloaded on) once it is not [latest] at all: a beta after
/// the scooter went back to stable, or a release since pulled. It is
/// neither sent nor offered again. The kept build, or null. The app's own
/// check passes only [latest]: away from the scooter it may look on another
/// channel than the one the build was kept for.
Future<HeldBuild?> dropSuperseded(Prefs prefs, HeldBuild? held, Release? latest, {bool unlessNewest = false}) async {
  if (held == null || latest == null) return held;
  if (unlessNewest ? latest.build == held.release.build : latest.build <= held.release.build) return held;
  await prefs.setHeldOpenDash(null);
  try {
    await held.apk.delete();
  } catch (_) {}
  return null;
}

/// Downloads [r] into [dir], checks it as the foreground does (the release's
/// checksum, OpenDash's package, its release key) and keeps it as the only
/// build there. Null when any of that fails; what was kept before stays.
Future<HeldBuild?> fetchInBackground(Prefs prefs, http.Client client, Release r, Directory dir, Inspect inspect) async {
  final incoming = Directory('${dir.path}/incoming');
  try {
    await clearDownloads(incoming);
    final path = await download(client, r, incoming, (_, _) {});
    final verdict = verifyApk(
      fileSha256: await sha256OfFile(path),
      expectedSha256: r.sha256,
      info: await inspect(path),
      pinnedCert: kOpenDashCertSha256,
      expectedPackage: kOpenDashPackage,
    );
    if (verdict is! Official) return null;
    final kept = File('${dir.path}/${r.apkName}');
    await File(path).rename(kept.path);
    await prefs.setHeldOpenDash({
      'version': r.version,
      'build': r.build,
      'apk': r.apkName,
      'sha256': r.sha256,
      'notes': r.notes,
      'published': r.published,
      'prerelease': r.prerelease,
      'path': kept.path,
    });
    for (final f in dir.listSync()) {
      if (f.path != kept.path) await f.delete(recursive: true).catchError((_) => f);
    }
    return (release: r, apk: kept);
  } catch (_) {
    return null;
  } finally {
    await clearDownloads(incoming);
  }
}

/// The scooters to try, newest seen first: each one's last address, then
/// the others it was reached at.
List<String> knownAddresses(List<Recent> recents, {int scooters = 3}) {
  final sorted = [...recents]..sort((a, b) => b.seen.compareTo(a.seen));
  return {
    for (final r in sorted.take(scooters)) ...[r.host, ...r.addresses],
  }.toList();
}

/// Sends [held] to a scooter on the network, as the foreground auto-send
/// does, when OpenDash there wants it ([acceptsUnasked]). Only a scooter
/// that already allows this phone's key: one that would have to ask its
/// rider is left alone. Never installs, restarts or removes anything.
/// Gives up after [budget]. Says what happened, for the log.
Future<String> sendInBackground(
  Prefs prefs,
  Adb adb,
  HeldBuild held,
  Directory tmp, {
  required Stream<DiscoveredDevice> Function() discover,
  required Future<void> Function(String title, String body) notify,
  Duration budget = const Duration(minutes: 4),
}) async {
  try {
    return await _send(prefs, adb, held, tmp, discover, notify).timeout(budget);
  } on TimeoutException {
    await adb.cancelTransfer().catchError((_) {});
    return 'gave up after ${budget.inMinutes} min';
  } catch (e) {
    return 'stopped (${e.runtimeType})';
  } finally {
    await adb.disconnect().catchError((_) {});
  }
}

Future<String> _send(Prefs prefs, Adb adb, HeldBuild held, Directory tmp, Stream<DiscoveredDevice> Function() discover,
    Future<void> Function(String, String) notify) async {
  final r = held.release;
  final tried = <String>{};
  var refused = false;
  Future<bool> reach(String host) async {
    if (!tried.add(host)) return false;
    final outcome = await adb.connectKnown(host);
    if (outcome == ConnectOutcome.unauthorized) refused = true;
    return outcome == ConnectOutcome.ok;
  }

  var connected = false;
  for (final h in knownAddresses(prefs.recents)) {
    if (connected = await reach(h)) break;
  }
  if (!connected) {
    await for (final d in discover()) {
      if (!d.diagnostics) continue;
      for (final a in [d.preferred, ...d.addresses]) {
        if (connected = await reach(a.host)) break;
      }
      if (connected) break;
    }
  }
  if (!connected) return refused ? 'the scooter does not allow this phone yet' : 'no scooter found';

  final accepts = parseAccepts((await adb.shell('cat $kOpenDashInbox/accepts.json')).output);
  // The scooter's channel, kept as a visit in the app keeps it: the next
  // run checks on it (a rider who went back to stable hears of no betas).
  final beta = accepts?.beta;
  if (beta != null) await prefs.setLastScooterBeta(beta);
  final staged = parseStagedBuild((await adb.shell('cat $kOpenDashInbox/incoming/opendash-release.json')).output);
  // A copy signed by another key can claim any build: nothing is sent to it.
  final signers = await installedSigners(adb.shell, kOpenDashPackage);
  final installed = signers != null && !signers.contains(openDashCertDigest) ? null : accepts?.installed;
  if (!acceptsUnasked(r, accepts, installed: installed, companionSkipped: prefs.skippedOpenDash, staged: staged)) {
    return 'not wanted (${accepts == null ? 'no answer from OpenDash' : 'auto ${accepts.auto}, installed ${accepts.installed}, staged $staged'})';
  }
  if (await sha256OfFile(held.apk.path) != r.sha256.toLowerCase()) return 'the kept build no longer matches its checksum';
  await tmp.create(recursive: true);
  await stageInInbox(adb, held.apk.path, r, tmp, manual: false, step: OpStep('send', 'Send it to the scooter'), changed: () {});
  await notify('OpenDash ${r.version} is on your scooter', "Install it from the dashboard's home screen when you're parked.");
  return 'sent ${r.build}';
}

/// What the background run needs of the phone, injected so tests need none.
typedef BackgroundPlatform = ({
  Adb adb,
  Future<NetworkState> Function() network,
  Future<bool> Function() appInForeground,
  Inspect inspect,
  Directory dir,
  Stream<DiscoveredDevice> Function() discover,
  Future<LanOffer?> Function(HeldBuild held) offer,
  void Function(String line) log,
});

/// After the background check: download [latest] when it is worth keeping
/// ([shouldFetchInBackground]), send the kept build to the scooter
/// ([sendInBackground], with [Prefs.sendInBackground]), then offer it on the
/// local network for up to [offerFor], ending by [deadline] at the latest.
/// While the app's own screen is up, the app sends and offers by itself.
Future<void> deliverInBackground({
  required Prefs prefs,
  required http.Client client,
  required Release? latest,
  required BackgroundPlatform platform,
  required Future<void> Function(String title, String body) notify,
  required DateTime deadline,
  Duration offerFor = const Duration(minutes: 4),
  DateTime Function() now = DateTime.now,
}) async {
  final p = platform;
  try {
    final net = await p.network();
    var held = heldBuild(prefs);
    if (latest != null &&
        shouldFetchInBackground(latest,
            unmetered: net.unmetered,
            seenBuild: CompanionCatalog.openDashBuild(prefs),
            skipped: prefs.skippedOpenDash,
            heldBuild: held?.release.build)) {
      final got = await fetchInBackground(prefs, client, latest, p.dir, p.inspect);
      p.log('background: download ${latest.build} ${got == null ? 'failed' : 'kept'}');
      held = got ?? held;
    }
    final behind = held?.release.build;
    held = await dropSuperseded(prefs, held, latest, unlessNewest: true);
    if (behind != null && held == null) p.log('background: kept $behind is not the newest (${latest!.build}), let go');
    // Only the newest goes to the scooter: one a newer release has passed
    // would take the rider one step, to a build already behind.
    if (held == null || latest == null || held.release.build != latest.build) return;
    if (!prefs.sendInBackground || await p.appInForeground()) return;
    final sent = await sendInBackground(prefs, p.adb, held, Directory('${p.dir.path}/send'), discover: p.discover, notify: notify);
    p.log('background: send ${held.release.build}: $sent');
    if (!(await p.network()).wifi) return;
    final left = deadline.difference(now());
    if (left <= Duration.zero) return;
    final offer = await p.offer(held);
    if (offer == null) return;
    p.log('background: offering ${held.release.build} on the local network');
    await Future<void>.delayed(left < offerFor ? left : offerFor);
    await offer.stop();
  } catch (e) {
    p.log('background: stopped (${e.runtimeType})');
  }
}
