import 'dart:async';
import 'dart:io';

import '../adb/adb.dart';
import '../adb/adb_api.g.dart';
import '../releases/release.dart';
import '../releases/verify.dart';
import 'apk_signer.dart';
import 'catalog_format.dart';
import 'ids.dart';
import 'operations.dart';
import 'parse.dart';

/// OpenDash Link is a part of OpenDash, like OpenDash Helper: the small app
/// that carries the over-the-air update link (a VPN for OpenDash's updates,
/// nothing else). Unlike the helper it does not ride inside OpenDash's APK: it
/// has releases of its own ([kLinkReleasesRepo], signed APKs only), read the
/// way OpenDash's are, by the asset [kLinkReleaseFile].
///
/// It is installed and kept current with every install or update of OpenDash
/// from here, for a rider who has "Over-the-air updates" on, and its Android
/// VPN consent is switched on over the cable so the scooter never has to ask.
const kLinkReleaseFile = 'link-release.json';

/// The first OpenDash build that can use OpenDash Link (0.6.0-beta.31). An
/// OpenDash older than this has no use for it: beside one, nothing of it is
/// installed and no link settings are handed over, so this companion behaves
/// with an older OpenDash (the stable 0.5) exactly as the one before it did.
const kLinkFirstOpenDashBuild = 59981;

/// OpenDash Link as the companion installs it: this build's own values, with
/// what the signed list of apps says of it in their place when it names it
/// (`parts`, [CatalogPart]): where its releases are, the lowest OpenDash that
/// can use it, and whether it has been withdrawn. An entry that would move it
/// to another package, or to another signing key than OpenDash's, is ignored.
CatalogPart linkPart(List<CatalogPart> listed, {String openDashCert = kOpenDashCertSha256}) {
  const builtIn = CatalogPart(
    id: 'link',
    name: 'OpenDash Link',
    package: kLinkEnginePackage,
    releasesRepo: kLinkReleasesRepo,
    releaseFile: kLinkReleaseFile,
    signer: '',
    minOpenDash: kLinkFirstOpenDashBuild,
    needs: 'link',
  );
  final cert = openDashCert.toLowerCase().replaceAll(':', '');
  for (final p in listed) {
    if (p.id == 'link' && p.package == kLinkEnginePackage && p.signer == cert) {
      return CatalogPart(
        id: p.id,
        name: p.name,
        package: p.package,
        releasesRepo: p.releasesRepo,
        releaseFile: p.releaseFile,
        signer: p.signer,
        // Never below what this build knows to be the first that can use it.
        minOpenDash: p.minOpenDash > kLinkFirstOpenDashBuild ? p.minOpenDash : kLinkFirstOpenDashBuild,
        needs: 'link',
        withdrawn: p.withdrawn,
      );
    }
  }
  return builtIn;
}

/// Whether OpenDash Link goes with an OpenDash of [openDashBuild]: the rider
/// has over-the-air updates on, that OpenDash can use it, and it has not been
/// withdrawn. With an unknown build (a file whose version could not be read)
/// it does not: nothing is installed on a guess.
bool linkGoesWith({required bool linkOn, required int? openDashBuild, required CatalogPart part}) =>
    linkOn && !part.withdrawn && openDashBuild != null && openDashBuild >= part.minOpenDash;

const kLinkEngineNoRelease = "Couldn't find OpenDash Link to download. OpenDash offers it on the scooter.";
const kLinkEngineDownloadFailed = "Couldn't download OpenDash Link. OpenDash offers it on the scooter.";
const kLinkEngineRejected = "The OpenDash Link that came down didn't pass its checks, so it wasn't installed.";
const kLinkEngineInstallFailed = "Couldn't install OpenDash Link. OpenDash offers it on the scooter.";
const kLinkEngineNoConsent = "Couldn't allow OpenDash Link's VPN. The scooter asks for it when over-the-air updates start.";
const kLinkEngineNotRemoved = "Couldn't remove OpenDash Link. Uninstall it in Android's settings, Apps.";

/// The command that gives OpenDash Link Android's VPN consent: what tapping
/// OK on Android's own "connection request" dialog sets.
const kLinkVpnConsent = 'appops set $kLinkEnginePackage ACTIVATE_VPN allow';

/// Looks the newest OpenDash Link release up.
typedef LinkLatest = Future<ReleaseCheck> Function();

/// Downloads [release]'s APK into [dir], returning its path.
typedef LinkFetch = Future<String> Function(Release release, Directory dir, void Function(int sent, int total) onProgress);

/// The build of the OpenDash Link on the scooter, or null when there is none.
Future<int?> installedLinkBuild(Adb adb) async {
  final r = await adb.shell('dumpsys package $kLinkEnginePackage');
  if (r.exitCode != 0 || !r.output.contains('versionCode=')) return null;
  return parseDumpsysVersion(r.output).versionCode;
}

/// Installs or updates OpenDash Link and allows its VPN, with OpenDash.
/// Never fails an install: every problem is a warning, and OpenDash offers the
/// app itself on the scooter.
///
/// What it does, in order, each noted in [OpStep.detail] / [OpStep.cause] for
/// the app's log:
/// 1. reads the build on the scooter;
/// 2. asks for the newest release ([latest]); with none found, an engine that
///    is already there is kept as it is;
/// 3. when the release is newer: downloads it ([fetch]), checks it (the
///    release's sha256, the package, OpenDash's signing key: [inspect],
///    [fileSha256]), and installs it over the cable, removing first a copy
///    signed by another key (Android refuses a key change);
/// 4. allows its VPN ([kLinkVpnConsent]), read back.
(OpStep, StepAction) linkEngineStep(
  Adb adb, {
  required LinkLatest latest,
  required LinkFetch fetch,
  required Future<ApkInfo?> Function(String path) inspect,
  Future<String> Function(String path) fileSha256 = sha256OfFile,
  String cert = kOpenDashCertSha256,
}) => (
  OpStep('link-engine', 'Install OpenDash Link'),
  (step, changed) async {
    final notes = <String>[];
    void note(String line) {
      notes.add(line);
      step.cause = notes.join('; ');
    }

    int? installed;
    try {
      installed = await installedLinkBuild(adb);
    } catch (e) {
      note('read installed: ${e is AdbFailure ? e.cause : e}');
    }
    note('installed build ${installed ?? 'none'}');

    Release? release;
    try {
      final check = await latest();
      if (check is ReleaseFound) release = check.release;
      note(release == null ? 'no release found (${check.runtimeType})' : 'latest build ${release.build}');
    } catch (e) {
      note('release check failed: ${e.runtimeType}');
    }

    StepWarning? warning;
    if (release == null) {
      if (installed == null) warning = const StepWarning(kLinkEngineNoRelease);
    } else if (installed == null || release.build > installed) {
      warning = await _install(adb, release, fetch, inspect, fileSha256, cert, step, changed, note);
      if (warning == null) {
        step.detail = installed == null ? 'Installed OpenDash Link ${release.version}' : 'Updated OpenDash Link to ${release.version}';
        installed = release.build;
        changed();
      }
    } else {
      step.detail = 'OpenDash Link is up to date';
      changed();
    }

    // The VPN is allowed for whatever engine is there, new or old.
    if (installed != null) {
      // Android 13+ hides the VPN's ongoing notification ("OpenDash is keeping
      // itself up to date") unless notifications are allowed; older Android
      // has no such permission and says so, which is fine.
      try {
        await adb.shell('pm grant $kLinkEnginePackage android.permission.POST_NOTIFICATIONS');
      } catch (_) {}
      try {
        final r = await adb.shell(kLinkVpnConsent);
        final after = await adb.shell('appops get $kLinkEnginePackage ACTIVATE_VPN');
        final allowed = r.exitCode == 0 && after.output.contains('allow');
        note('vpn consent ${allowed ? 'allowed' : 'not allowed (exit ${r.exitCode})'}');
        if (!allowed) warning ??= const StepWarning(kLinkEngineNoConsent);
      } catch (e) {
        note('vpn consent: ${e is AdbFailure ? e.cause : e}');
        warning ??= const StepWarning(kLinkEngineNoConsent);
      }
    }
    if (warning != null) throw warning;
  },
);

Future<StepWarning?> _install(
  Adb adb,
  Release release,
  LinkFetch fetch,
  Future<ApkInfo?> Function(String path) inspect,
  Future<String> Function(String path) fileSha256,
  String cert,
  OpStep step,
  void Function() changed,
  void Function(String) note,
) async {
  final dir = await Directory.systemTemp.createTemp('opendash-link-');
  try {
    final String path;
    try {
      path = await fetch(release, dir, (sent, total) {
        step.progress = total == 0 ? null : sent / total;
        changed();
      });
    } catch (e) {
      note('download failed: ${e.runtimeType}');
      return const StepWarning(kLinkEngineDownloadFailed);
    } finally {
      step.progress = null;
    }
    final verdict = verifyApk(
      fileSha256: await fileSha256(path),
      expectedSha256: release.sha256,
      info: await inspect(path),
      pinnedCert: cert,
      expectedPackage: kLinkEnginePackage,
    );
    if (verdict is! Official) {
      note('rejected: ${verdict is Rejected ? verdict.why : 'not signed with the release key'}');
      return const StepWarning(kLinkEngineRejected);
    }
    try {
      // A copy signed by someone else can't be updated over, and could never
      // be bound by OpenDash: it goes first.
      final want = fileSigners(path);
      final have = await installedSigners(adb.shell, kLinkEnginePackage);
      if (want != null && have != null && have.isNotEmpty && !have.any(want.contains)) {
        await adb.shell('pm uninstall $kLinkEnginePackage');
        note('replaced a copy signed by another key');
      }
      await adb.install(path, const ['-r']);
      note('installed build ${release.build}');
      return null;
    } catch (e) {
      note('install failed: ${e is AdbFailure ? e.cause : e}');
      return const StepWarning(kLinkEngineInstallFailed);
    }
  } finally {
    await dir.delete(recursive: true).catchError((_) => dir);
  }
}

/// Uninstalls OpenDash Link with OpenDash: it is of no use without it.
(OpStep, StepAction) linkEngineRemoveStep(Adb adb) => (
  OpStep('link-engine', 'Remove OpenDash Link'),
  (step, changed) async {
    try {
      if (!(await adb.shell('pm path $kLinkEnginePackage')).output.contains('package:')) {
        step.detail = 'Not installed';
        return;
      }
      final r = await adb.shell('pm uninstall $kLinkEnginePackage');
      if (!r.output.contains('Success')) throw StateError(r.output.trim());
    } catch (e) {
      step.cause = e is AdbFailure ? e.cause : '$e';
      throw const StepWarning(kLinkEngineNotRemoved);
    }
  },
);
