import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../adb/adb.dart';
import '../adb/adb_api.g.dart';
import '../releases/release.dart';
import '../releases/verify.dart' show sha256OfFile;
import 'app_install.dart' show validPackageName;
import 'catalog_format.dart' show versionHeld, versionParts;
import 'ids.dart';
import 'known_apps.dart' show SignerCheck;
import 'mozilla_archive.dart';
import 'operations.dart';
import 'pm_errors.dart';

// The setup step after OpenDash is installed that offers OpenDash's own
// phone projection apps (OpenAuto, OpenPlay) from the signed catalogue.
// Every rule is here; the screen only shows what [ProjectionOffer] says.

/// Which phone the rider brings, or none for now.
enum ProjectionChoice { android, iphone, both, notNow }

/// The catalogue ids, and which phone each is for.
const kOpenAutoId = 'openauto';
const kOpenPlayId = 'openplay';

/// Copies S1 Mods renamed (flagged by its `com.asjohn720.` prefix in the
/// catalogue): offered for removal beside the app they stand in for.
const _s1ModsCopies = {
  'com.asjohn720.openauto': (kOpenAutoId, "S1 Mods' Android Auto"),
  'com.asjohn720.androidauto': (kOpenAutoId, "S1 Mods' Android Auto"),
  'com.asjohn720.openplay': (kOpenPlayId, "S1 Mods' CarPlay"),
};

final _githubReleases = RegExp(r'^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/releases/?$');
final _sha = RegExp(r'^[0-9a-f]{64}$');

/// Where a catalogue app's releases are read from, by its `releaseUrl`.
enum ReleaseHost {
  /// GitHub's release API, or a mirror that speaks it.
  github,

  /// Mozilla's archive (`archive.mozilla.org/pub/<product>/releases/`).
  mozillaArchive,
}

/// A catalogue app this build can install from its releases: one of the
/// projection apps, or any other entry the Apps tab offers.
class ProjectionApp {
  const ProjectionApp({
    required this.id,
    required this.name,
    required this.package,
    required this.repo,
    required this.signer,
    this.asset = '',
    this.previews = false,
    this.abiAssets = const {},
    this.releaseTitle = '',
    this.releasesToSearch = 10,
    this.holds = const {},
    this.host = ReleaseHost.github,
  });

  final String id;

  /// What the app calls itself ("OpenAuto").
  final String name;
  final String package;

  /// `owner/name` on GitHub; the product on Mozilla's archive.
  final String repo;

  final ReleaseHost host;

  /// Lower-case SHA-256 of its release certificate.
  final String signer;

  /// The pattern a release asset's whole name must match; empty for the
  /// first APK that is not a debug build.
  final String asset;

  /// Its project publishes pre-releases only.
  final bool previews;

  /// A smaller build's asset pattern for a processor type, by ABI name.
  final Map<String, String> abiAssets;

  /// A pattern the release's title must match ('' for any).
  final String releaseTitle;

  /// How many of the newest releases are looked through.
  final int releasesToSearch;

  /// The entry's `skipVersions` and `maxVersion`: releases never offered.
  final Map<String, Object?> holds;

  bool get forIphone => id == kOpenPlayId;

  /// The asset pattern for a scooter that supports [abis], best first.
  String assetFor(List<String> abis) {
    for (final abi in abis) {
      final pattern = abiAssets[abi];
      if (pattern != null) return pattern;
    }
    return asset;
  }
}

/// [apps]' OpenAuto and OpenPlay entries that can be installed: listed, not
/// hidden or pulled, under a valid package, with a GitHub release list and a
/// signer to hold the download to.
List<ProjectionApp> projectionApps(List<Map<String, Object?>> apps) => [
  for (final id in const [kOpenAutoId, kOpenPlayId])
    if (apps.where((e) => e['id'] == id).firstOrNull case final e?) ?_app(e),
];

/// [e] as an app this build can install, whichever it is; null when its
/// releases are somewhere this build can't read (only GitHub and Mozilla's
/// archive), it has no signer to hold the download to, is pulled, or
/// (unless [hidden] allows it, for an update of one the rider has) hidden.
ProjectionApp? installableApp(Map<String, Object?> e, {bool hidden = false}) => _app(e, hidden: hidden);

ProjectionApp? _app(Map<String, Object?> e, {bool hidden = false}) {
  if ((!hidden && e['hidden'] == true) || e['revoked'] == true || e['comingSoon'] == true || e['systemApp'] == true) return null;
  final package = e['package'], url = e['releaseUrl'], signer = e['signer'], name = e['appName'] ?? e['name'];
  if (package is! String || !validPackageName(package) || url is! String || signer is! String || name is! String) return null;
  final m = _githubReleases.firstMatch(url);
  final product = m == null ? archiveProduct(url) : null;
  final pin = signer.toLowerCase().replaceAll(':', '');
  if ((m == null && product == null) || !_sha.hasMatch(pin)) return null;
  final asset = e['asset'] is String ? e['asset']! as String : '';
  final abiAssets = <String, String>{
    if (e['abiAssets'] case final Map m)
      for (final MapEntry(:key, :value) in m.entries)
        if (key is String && value is String) key: value,
  };
  final title = e['releaseTitle'] is String ? e['releaseTitle']! as String : '';
  try {
    for (final p in [asset, title, ...abiAssets.values]) {
      RegExp(p);
    }
  } on FormatException {
    return null;
  }
  final search = e['releasesToSearch'];
  return ProjectionApp(
    id: e['id']! as String,
    name: name,
    package: package,
    repo: m != null ? '${m[1]}/${m[2]}' : product!,
    host: m != null ? ReleaseHost.github : ReleaseHost.mozillaArchive,
    signer: pin,
    asset: asset,
    previews: e['previews'] == true,
    abiAssets: Map.unmodifiable(abiAssets),
    releaseTitle: title,
    releasesToSearch: search is int ? search.clamp(1, 100) : 10,
    holds: {'skipVersions': ?e['skipVersions'], 'maxVersion': ?e['maxVersion']},
  );
}

/// An app on the scooter that one of [ProjectionApp] replaces.
class OldCopy {
  const OldCopy({required this.package, required this.name, required this.forApp});
  final String package;
  final String name;

  /// The [ProjectionApp.id] that takes its place.
  final String forApp;
}

/// The apps on the scooter ([installed], by package) that a projection app
/// replaces: catalogue entries whose `replacedBy` names it, and S1 Mods'
/// renamed copies.
List<OldCopy> oldCopies(List<Map<String, Object?>> apps, Set<String> installed) =>
    replacedCopies(apps, installed, forIds: const {kOpenAutoId, kOpenPlayId});

/// The apps on the scooter ([installed], by package) that an app of
/// [forIds] (any, when null) replaces: catalogue entries whose `replacedBy`
/// names it, and S1 Mods' renamed copies of the projection apps.
List<OldCopy> replacedCopies(List<Map<String, Object?>> apps, Set<String> installed, {Set<String>? forIds}) {
  final out = <OldCopy>[];
  for (final e in apps) {
    final by = e['replacedBy'], pkg = e['package'], name = e['name'];
    if (by is String && by.isNotEmpty && (forIds == null || forIds.contains(by)) && pkg is String && name is String && installed.contains(pkg)) {
      out.add(OldCopy(package: pkg, name: name, forApp: by));
    }
  }
  for (final MapEntry(key: pkg, value: (forApp, name)) in _s1ModsCopies.entries) {
    if ((forIds == null || forIds.contains(forApp)) && installed.contains(pkg) && !out.any((o) => o.package == pkg)) {
      out.add(OldCopy(package: pkg, name: name, forApp: forApp));
    }
  }
  return out;
}

/// A projection app with the release it would be installed from.
typedef Offered = ({ProjectionApp app, Release release});

/// What the setup step offers, when it is shown at all.
class ProjectionOffer {
  const ProjectionOffer({required this.apps, this.old = const []});

  /// One or both apps, OpenAuto first.
  final List<Offered> apps;

  /// What each could replace on the scooter.
  final List<OldCopy> old;

  Offered? get android => apps.where((a) => !a.app.forIphone).firstOrNull;
  Offered? get iphone => apps.where((a) => a.app.forIphone).firstOrNull;

  /// The choices on the screen, in order: Both only when both can be had.
  List<ProjectionChoice> get choices => [
    if (android != null) ProjectionChoice.android,
    if (iphone != null) ProjectionChoice.iphone,
    if (android != null && iphone != null) ProjectionChoice.both,
    ProjectionChoice.notNow,
  ];

  /// This app runs on an Android phone, so OpenAuto, when it is offered.
  ProjectionChoice get preselected => android != null ? ProjectionChoice.android : ProjectionChoice.iphone;

  /// What [choice] installs.
  List<Offered> chosen(ProjectionChoice choice) => switch (choice) {
    ProjectionChoice.android => [?android],
    ProjectionChoice.iphone => [?iphone],
    ProjectionChoice.both => apps,
    ProjectionChoice.notNow => const [],
  };

  /// The old copies [choice] would replace, each offered unticked.
  List<OldCopy> replacedBy(ProjectionChoice choice) {
    final ids = {for (final a in chosen(choice)) a.app.id};
    return [for (final o in old) if (ids.contains(o.forApp)) o];
  }
}

/// Whether to show the step, and with what. Null, and setup goes on as
/// before, once the rider has answered ([asked]), when the catalogue has
/// neither app, or when neither has a release found ([found], by id) and is
/// missing from the scooter. [installed]: the scooter's packages, with
/// whether each catalogue app among them is signed by its developer.
ProjectionOffer? decideOffer({
  required bool asked,
  required List<ProjectionApp> apps,
  required Map<String, Release> found,
  required Map<String, SignerCheck?> installed,
  List<OldCopy> old = const [],
}) {
  if (asked) return null;
  final offered = <Offered>[
    for (final app in apps)
      // One there signed by someone else is offered: Android's refusal
      // then says why.
      if (found[app.id] case final r? when !installed.containsKey(app.package) || installed[app.package] == SignerCheck.mismatch)
        (app: app, release: r),
  ];
  if (offered.isEmpty) return null;
  return ProjectionOffer(apps: offered, old: old);
}

/// The asset of [gh] (one GitHub release) that [app] installs on a scooter
/// that supports [abis], as a [Release]; null when the release is not one
/// to offer.
Release? pickRelease(ProjectionApp app, Map gh, {String? pin, bool api = true, List<String> abis = const []}) {
  if (gh['draft'] == true) return null;
  final tag = gh['tag_name'];
  if (tag is! String) return null;
  final version = tag.replaceFirst(RegExp('^v'), '');
  // A pre-release by its label, as OpenDash judges it: Organic Maps' tags
  // (2026.12.23-1-android) carry a dash and are full releases.
  if (!app.previews && (gh['prerelease'] == true || versionParts(version).pre.isNotEmpty)) return null;
  if (app.releaseTitle.isNotEmpty && !RegExp(app.releaseTitle).hasMatch('${gh['name'] ?? ''}')) return null;
  if (app.holds.isNotEmpty && versionHeld(app.holds, version)) return null;
  final assets = gh['assets'];
  if (assets is! List) return null;
  final asset = app.assetFor(abis);
  final pattern = asset.isEmpty ? null : RegExp('^(?:$asset)\$');
  for (final a in assets) {
    if (a case {'name': final String name, 'browser_download_url': final String url}) {
      final match = pattern != null ? pattern.hasMatch(name) : name.endsWith('.apk') && !name.toLowerCase().contains('debug');
      if (!match || !url.startsWith('https://')) continue;
      final digest = a['digest'];
      final sha = digest is String && digest.startsWith('sha256:') ? digest.substring(7).toLowerCase() : '';
      return Release(
        version: version,
        build: 0,
        sha256: _sha.hasMatch(sha) ? sha : '',
        apkUrl: url,
        // The local file's name: never one a release chose.
        apkName: '${app.id}.apk',
        apiAssetUrl: api && a['id'] is int ? 'https://api.github.com/repos/${app.repo}/releases/assets/${a['id']}' : null,
        url: gh['html_url'] is String ? gh['html_url'] as String : '',
        prerelease: gh['prerelease'] == true,
        certSha256: pin,
        notes: gh['body'] is String ? gh['body'] as String : '',
        size: a['size'] is int ? a['size'] as int : 0,
      );
    }
  }
  return null;
}

/// The newest release of [app] to install, asked of each of [sources] in
/// turn (GitHub's API, or a mirror that speaks it), or of Mozilla's archive
/// for an app published there (it has no mirror); null when none has one.
Future<Release?> findRelease(
  http.Client client,
  ProjectionApp app,
  List<UpdateSource> sources, {
  http.Client Function(String certSha256) pinned = pinnedClient,
  Duration within = const Duration(seconds: 15),
  List<String> abis = const [],
}) async {
  if (app.host == ReleaseHost.mozillaArchive) {
    return findArchiveRelease(client,
        id: app.id, product: app.repo, asset: app.assetFor(abis), search: app.releasesToSearch, holds: app.holds, within: within);
  }
  for (final source in sources) {
    final pin = source.certSha256;
    final c = pin == null ? client : pinned(pin);
    try {
      final res = await c
          .get(Uri.parse('${source.url}/repos/${app.repo}/releases?per_page=${app.releasesToSearch}'),
              headers: const {'User-Agent': kUserAgent, 'Accept': 'application/vnd.github+json'})
          .timeout(within);
      if (res.statusCode != 200) continue;
      final list = jsonDecode(res.body);
      if (list is! List) continue;
      final api = Uri.tryParse(source.url)?.host == 'api.github.com';
      for (final r in list) {
        if (r is! Map) continue;
        final picked = pickRelease(app, r, pin: pin, api: api, abis: abis);
        if (picked != null) return picked;
      }
      // This source answered with nothing to install: another may still.
    } catch (_) {
      // No answer: the next source.
    } finally {
      if (pin != null) c.close();
    }
  }
  return null;
}

/// Why a downloaded file is not [app], or null when it is: the release's
/// checksum when it gave one, then the package and its developer's key.
String? apkProblem(ProjectionApp app, {required String fileSha256, required String expectedSha256, required ApkInfo? info}) {
  if (expectedSha256.isNotEmpty && fileSha256.toLowerCase() != expectedSha256) return "The download doesn't match the release's checksum.";
  if (info == null) return 'The download is not an Android app.';
  if (info.packageName != app.package) return "The download isn't ${app.name}.";
  if (!info.certSha256.any((c) => c.toLowerCase().replaceAll(':', '') == app.signer)) return "The download isn't signed by ${app.name}'s developer.";
  return null;
}

const kAddLater = 'You can add it later from Apps on the scooter.';
const kReconnecting = 'Making sure the scooter answers…';

/// How long a release found stays the one to install: one found earlier is
/// asked for again right before its download, as a newer one may be out.
const kReleaseFreshFor = Duration(minutes: 3);

/// Whether releases found at [foundAt] are to be looked up again at [now].
bool releaseStale(DateTime? foundAt, DateTime now) => foundAt == null || now.difference(foundAt) > kReleaseFreshFor;

/// Downloads, checks and installs each of [apps], then removes each of
/// [remove] once the app that replaces it is in. One app that fails does
/// not hold back the other: it is a warning while another is to come.
/// [recheck], when given, is asked for each app's newest release before its
/// download; its answer is installed instead, and none keeps the one found.
/// [relink], when given, makes sure the scooter answers before each install
/// (OpenDash's restart can drop the link): null when it does, else why not.
Operation projectionInstallOps(
  Adb adb,
  http.Client client,
  List<Offered> apps,
  Directory dir, {
  required Future<ApkInfo?> Function(String path) inspect,
  List<OldCopy> remove = const [],
  Duration idleTimeout = const Duration(seconds: 30),
  Future<Release?> Function(ProjectionApp app)? recheck,
  Future<String?> Function()? relink,
  bool update = false,
  String later = kAddLater,
}) {
  for (final o in remove) {
    if (isStockPackage(o.package) || o.package == kOpenDashPackage || o.package == kHelperPackage || !validPackageName(o.package)) {
      throw ArgumentError.value(o.package, 'remove', 'never removed here');
    }
  }
  final failed = <String>{};
  final names = [for (final a in apps) a.app.name];
  final plan = <(OpStep, StepAction)>[];
  for (final (i, a) in apps.indexed) {
    final last = i == apps.length - 1;
    late String path;
    // Fails the operation for the last app, warns and goes on otherwise.
    Never fail(String why) {
      failed.add(a.app.id);
      final text = '$why $later';
      if (last) throw StepError(text);
      throw StepWarning(text);
    }

    plan.add((
      OpStep('download-${a.app.id}', 'Download ${a.app.name}'),
      (step, changed) async {
        var release = a.release;
        if (recheck != null) {
          step.detail = 'Looking for the newest version…';
          changed();
          release = await recheck(a.app) ?? release;
          step.detail = null;
          if (release.version != a.release.version) step.cause = 'newer: ${release.version}';
        }
        final sub = Directory('${dir.path}/${a.app.id}');
        try {
          if (sub.existsSync()) await sub.delete(recursive: true);
          path = await download(client, release, sub, (sent, total) {
            step.progress = total == 0 ? null : sent / total;
            changed();
          }, idleTimeout: idleTimeout, isCancelled: () => step.cancelled);
        } on DownloadCancelled {
          rethrow;
        } catch (e) {
          step.cause = '${e.runtimeType}';
          fail('The download stopped. Check the internet connection.');
        }
        step.progress = null;
        final problem = apkProblem(a.app, fileSha256: await sha256OfFile(path), expectedSha256: release.sha256, info: await inspect(path));
        if (problem != null) {
          step.cause = 'verify';
          await File(path).delete().catchError((_) => File(path));
          fail(problem);
        }
      },
    ));
    plan.add((
      OpStep('install-${a.app.id}', '${update ? 'Update' : 'Install'} ${a.app.name}'),
      (step, changed) async {
        if (failed.contains(a.app.id)) throw const StepWarning('Not installed.');
        if (relink != null) {
          step.detail = kReconnecting;
          changed();
          final dead = await relink();
          step.detail = null;
          // Still dead: the install below fails as it always did.
          if (dead != null) step.cause = dead;
        }
        try {
          await adb.install(path, const ['-r'], onProgress: (sent, total) {
            final sentAll = total > 0 && sent >= total;
            step.progress = sentAll || total == 0 ? null : sent / total;
            step.detail = sentAll ? kInstallingOnScooter : null;
            changed();
          });
          step.detail = null;
        } on InstallFailure catch (e) {
          step.detail = null;
          step.cause = 'InstallFailure: ${installFailureCode(e.raw) ?? 'no code'}';
          fail(explainAppInstallFailure(e.raw));
        } on AdbFailure catch (e) {
          step.detail = null;
          step.cause = e.cause ?? step.cause;
          fail(e.message);
        }
      },
    ));
    for (final o in remove.where((o) => o.forApp == a.app.id)) {
      plan.add((
        OpStep('remove-${o.package}', 'Remove ${o.name}'),
        (step, changed) async {
          // Never the old one without the new one in its place.
          if (failed.contains(a.app.id)) throw StepWarning('Kept, as ${a.app.name} was not installed.');
          await pmUninstallStep(adb, o.package)(step, changed);
        },
      ));
    }
  }
  return Operation(
    '${update ? 'Updating' : 'Installing'} ${names.join(' and ')}',
    plan,
    cleanup: () async {
      if (dir.existsSync()) await dir.delete(recursive: true).catchError((_) => dir);
    },
    doneNote: update
        ? 'Updated ${names.join(' and ')}.'
        : "Installed ${names.join(' and ')}. ${names.length == 1 ? "It's" : "They're"} in Apps on the scooter.",
  );
}

/// The app's log line for how the step ended: our two apps' ids and step
/// ids only, never another app's package.
String describeProjectionOutcome(ProjectionChoice choice, Operation? op) {
  if (op == null) return 'projection setup: ${choice.name}';
  final failedAt = [
    for (final s in op.steps)
      if (s.state == StepState.failed || s.state == StepState.warning && !s.id.startsWith('remove-')) s.id,
  ];
  final removed = op.steps.where((s) => s.id.startsWith('remove-') && s.state == StepState.done).length;
  final outcome = op.cancelled
      ? 'stopped'
      : failedAt.isEmpty
      ? 'installed'
      : op.failed
      ? 'failed at ${failedAt.join(', ')}'
      : 'partly installed, not at ${failedAt.join(', ')}';
  return 'projection setup: ${choice.name}, $outcome${removed > 0 ? ', removed $removed older' : ''}';
}
