import '../adb/adb.dart';
import '../adb/adb_api.g.dart';
import 'apk_signer.dart';
import 'app_file.dart';
import 'catalog_format.dart' show flaggedFor;
import 'ids.dart';
import 'operations.dart';
import 'parse.dart';
import 'pm_errors.dart';

// Installing an app the rider chose on their phone. OpenDash offers none of
// these and has checked none: it only refuses the ones it must (flagged,
// the scooter's own software, OpenDash itself) and says what it can read.

/// Why an app file is not installed. The name is what the app's log keeps.
enum Refusal {
  /// Not an APK, nor a zip of APKs.
  notAnApp,

  /// A file that can't be read, or an app Android can't read.
  unreadable,

  /// A bundle without its base APK.
  noBase,

  /// A bundle whose pieces name different apps or signers.
  mismatched,

  /// On the catalogue's `flagged` list.
  flagged,

  /// OpenDash, its helper or this app: they have their own way in.
  openDash,

  /// Part of the scooter's own software.
  scooterSoftware,

  /// The scooter has the app signed by someone else: Android would refuse it.
  differentCopy,
}

/// Refusals about the file itself, rather than the app in it.
const kFileRefusals = {Refusal.notAnApp, Refusal.unreadable, Refusal.noBase, Refusal.mismatched};

/// The refusal sheet's title for [kind].
String refusalTitle(Refusal kind) => kFileRefusals.contains(kind) ? "Can't install this file" : "Can't install this app";

sealed class AppVerdict {
  const AppVerdict();
}

class InstallApp extends AppVerdict {
  const InstallApp();
}

/// The scooter has a newer build of the app: installed only once the rider
/// says so a second time.
class ConfirmDowngrade extends AppVerdict {
  const ConfirmDowngrade({this.installedVersion});
  final String? installedVersion;
}

class Refuse extends AppVerdict {
  const Refuse(this.kind, this.message);
  final Refusal kind;
  final String message;
}

/// What the scooter has under the app's package.
class ScooterCopy {
  const ScooterCopy({this.installed = false, this.system = false, this.versionCode, this.versionName, this.signers});
  static const none = ScooterCopy();
  final bool installed;

  /// Part of the scooter's system image, also when updated since.
  final bool system;
  final int? versionCode;
  final String? versionName;

  /// Its certificates' SHA-256, null when they couldn't be read.
  final List<String>? signers;
}

const kNotAnApp = "This file isn't an app. Choose an .apk file, or a bundle ending in .apks, .apkm or .xapk.";
const kUnreadable = "This file can't be read. It may be damaged, or locked so that only one installer can open it.";
const kNoBase = "This bundle is missing the app's main part, so it can't be installed.";
const kMismatched = "The parts of this bundle don't belong together: they're from different apps or signed by different people.";
const kOwnOpenDash = 'This is OpenDash. Install or update it on the Scooter tab, where Install from a file is too.';

/// OpenDash Link signed by anyone else: OpenDash only talks to its own.
const kOtherLink = "This copy of OpenDash Link isn't signed by OpenDash's developer, so OpenDash wouldn't use it. "
    'Get OpenDash Link from apps.opendash.abhijithvijayan.in.';

/// Said once OpenDash Link is installed from a file: it is no app in Apps.
const kLinkInstalled = 'Installed OpenDash Link. OpenDash uses it for over-the-air updates: turn them on in Settings, Updates on the scooter.';

const kOwnHelper = 'This is OpenDash Helper. It comes with OpenDash: installing or updating OpenDash brings it along.';
const kOwnCompanion = "This is OpenDash Companion, the app you're using. It updates itself on your phone.";

const kScooterSoftware = "This is part of the scooter's own software, which can't be replaced from here.";

final _packageName = RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$');

/// [pkg] is a package name, safe to put in a shell line.
bool validPackageName(String pkg) => _packageName.hasMatch(pkg);

/// The scooter's own software by name alone, before asking the scooter.
bool scooterSoftwareName(String pkg) => isStockPackage(pkg) || pkg == 'android' || pkg.startsWith('com.android.');

/// The flagged entry [flag], told to a rider about to install the app: the
/// reason was written for one already installed, so a closing "Remove it…"
/// sentence is left off.
String flaggedMessage(Map<String, Object?> flag) {
  final reason = '${flag['reason']}'.trim().replaceFirst(RegExp(r'(^|(?<=[.!?]))\s*Remove it\b[^.!?]*[.!?]?\s*$'), '').trim();
  return ["${flag['name']} is on OpenDash's list of unsafe apps.", if (reason.isNotEmpty) reason].join('\n\n');
}

/// [name] is on the scooter signed by someone else.
String differentCopyMessage(String name) =>
    'A different copy of $name is already on the scooter, from someone else. Remove it under On your scooter in Apps first, then try again.';

AppVerdict refusedFile(AppFileProblem p) => switch (p) {
  AppFileProblem.notAnApp => const Refuse(Refusal.notAnApp, kNotAnApp),
  AppFileProblem.unreadable => const Refuse(Refusal.unreadable, kUnreadable),
};

/// Whether to install [pieces], whose base Android read as [base] (null
/// when it couldn't), given the catalogue's [flagged] list and what the
/// scooter has under that package.
AppVerdict decideAppInstall({
  required List<ApkPiece> pieces,
  required ApkInfo? base,
  required List<Map<String, Object?>> flagged,
  ScooterCopy scooter = ScooterCopy.none,
}) {
  if (pieces.isEmpty) return const Refuse(Refusal.notAnApp, kNotAnApp);
  final bases = pieces.where((p) => p.isBase).toList();
  if (bases.isEmpty) return const Refuse(Refusal.noBase, kNoBase);
  if (bases.length > 1) return const Refuse(Refusal.mismatched, kMismatched);
  if (base == null || !_packageName.hasMatch(base.packageName) && base.packageName != 'android') return const Refuse(Refusal.unreadable, kUnreadable);
  final pkg = base.packageName;
  if (pieces.any((p) => p.package != pkg)) return const Refuse(Refusal.mismatched, kMismatched);
  final baseCerts = {...base.certSha256, ...?bases.single.signers};
  for (final p in pieces) {
    final certs = p.signers;
    if (certs != null && baseCerts.isNotEmpty && !certs.any(baseCerts.contains)) {
      return const Refuse(Refusal.mismatched, kMismatched);
    }
  }
  // Flagged too (`companion-on-scooter`), but said as what it is.
  if (pkg == kCompanionPackage) return const Refuse(Refusal.openDash, kOwnCompanion);
  final flag = flaggedFor(flagged, pkg, {...baseCerts, for (final p in pieces) ...?p.signers}.toList());
  if (flag != null) return Refuse(Refusal.flagged, flaggedMessage(flag));
  if (pkg == kOpenDashPackage) return const Refuse(Refusal.openDash, kOwnOpenDash);
  if (pkg == kHelperPackage) return const Refuse(Refusal.openDash, kOwnHelper);
  // OpenDash fetches Link itself only while the rider has the link on and
  // the scooter is online: a rider can also bring it from a file, as long as
  // it is OpenDash's own (rider report, 2026-12-22).
  if (pkg == kLinkEnginePackage && !baseCerts.contains(kOpenDashCertSha256)) return const Refuse(Refusal.openDash, kOtherLink);
  if (scooterSoftwareName(pkg) || scooter.system) return const Refuse(Refusal.scooterSoftware, kScooterSoftware);
  final theirs = scooter.signers;
  if (scooter.installed && theirs != null && baseCerts.isNotEmpty && !theirs.any(baseCerts.contains)) {
    return Refuse(Refusal.differentCopy, differentCopyMessage(base.label ?? pkg));
  }
  final had = scooter.versionCode;
  if (scooter.installed && had != null && base.versionCode < had) {
    return ConfirmDowngrade(installedVersion: scooter.versionName);
  }
  return const InstallApp();
}

const _systemDirs = ['/system/', '/vendor/', '/product/', '/system_ext/', '/odm/', '/apex/'];

/// What the scooter has under [pkg]. Only a valid package name is asked
/// about: it comes from a file the rider picked, and goes into a shell line.
Future<ScooterCopy> readScooterCopy(Adb adb, String pkg) async {
  if (!_packageName.hasMatch(pkg)) return ScooterCopy.none;
  final paths = [
    for (final l in (await adb.shell('pm path $pkg')).output.split('\n'))
      if (l.trim().startsWith('package:')) l.trim().substring('package:'.length),
  ];
  if (paths.isEmpty) return ScooterCopy.none;
  // An updated system app lives in /data, but is still listed as a system one.
  final system = paths.any((p) => _systemDirs.any(p.startsWith)) ||
      (await adb.shell('pm list packages -s')).output.split('\n').any((l) => l.trim() == 'package:$pkg');
  final v = parseDumpsysVersion((await adb.shell('dumpsys package $pkg')).output);
  // Read from the installed APK's signing block, as the app list does.
  final signers = system ? null : await installedSigners(adb.shell, pkg);
  return ScooterCopy(installed: true, system: system, versionCode: v.versionCode, versionName: v.versionName, signers: signers);
}

/// The scooter's processor's ABIs, best first (`ro.product.cpu.abilist`).
Future<List<String>> readAbis(Adb adb) async => [
  for (final a in (await adb.shell('getprop ro.product.cpu.abilist')).output.trim().split(','))
    if (a.trim().isNotEmpty) a.trim(),
];

/// Installs [paths] (one APK, or a split app's pieces) as an update of what
/// is there (`-r`), or over a newer build when [downgrade] (`-d`). Titles
/// and steps name no app: they go to the app's log; [doneNote] does not.
Operation appInstallOps(
  Adb adb,
  List<String> paths, {
  required bool downgrade,
  required String doneNote,
  Future<void> Function()? cleanup,
}) {
  final options = ['-r', if (downgrade) '-d'];
  return Operation(
    'Installing an app',
    [
      (
        OpStep('install', 'Install on the scooter'),
        (step, changed) async {
          void progress(int sent, int total) {
            final sentAll = total > 0 && sent >= total;
            step.progress = sentAll || total == 0 ? null : sent / total;
            step.detail = sentAll ? kInstallingOnScooter : null;
            changed();
          }

          try {
            if (paths.length == 1) {
              await adb.install(paths.single, options, onProgress: progress);
            } else {
              await adb.installMultiple(paths, options, onProgress: progress);
            }
            step.detail = null;
          } on InstallFailure catch (e) {
            step.cause = 'InstallFailure: ${installFailureCode(e.raw) ?? 'no code'}';
            throw StepError(explainAppInstallFailure(e.raw, downgrade: downgrade));
          }
        },
      ),
    ],
    cleanup: cleanup,
    doneNote: doneNote,
  );
}

/// The app's log line for one try: never the file's name, its path or the
/// app's name.
/// [pieces] in the file, [sent] of them sent once it is known.
String describeAppInstall({String? package, int? versionCode, int? pieces, int? sent, required String outcome}) => [
  'install an app:',
  ?package,
  if (versionCode != null) 'versionCode $versionCode',
  if (pieces != null) '${sent != null && sent != pieces ? '$sent of ' : ''}$pieces ${pieces == 1 ? 'piece' : 'pieces'}',
  outcome,
].join(' ');
