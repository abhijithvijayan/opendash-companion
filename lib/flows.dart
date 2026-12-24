import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'adb/adb.dart';
import 'adb/adb_api.g.dart';
import 'releases/release.dart';
import 'releases/verify.dart';
import 'scooter/diagnostics.dart';
import 'scooter/ids.dart';
import 'scooter/operations.dart';
import 'scooter/parse.dart';
import 'usage/companion_usage.dart';

/// Which screen to show when a scooter stays unauthorised after auto-provisioning.
enum AccessFallback { copyKey, sealed }

/// A scooter that refused provisioning can't be helped by copying a key
/// either; only an unreachable/unattempted one can. One that took the key is
/// never sealed: if it still isn't answering, it is restarting.
AccessFallback accessFallbackFor(ProvisionOutcome? provision) =>
    switch (provision) {
      null ||
      ProvisionOutcome.unreachable ||
      ProvisionOutcome.ok => AccessFallback.copyKey,
      ProvisionOutcome.unimplemented ||
      ProvisionOutcome.failed => AccessFallback.sealed,
    };

typedef Inspect = Future<ApkInfo?> Function(String path);

ManualRoute _companionByHand(Release r) => (
  url: releasePage(kCompanionRepo, release: r),
  hint: 'You can also download the Companion APK and install it yourself on this phone.',
  canPickApk: false,
);

const openDashFileHint = 'Already have the OpenDash APK on your phone? Choose it below. '
    'Otherwise, open the release page, download the .apk under Assets, then return here and choose it from Downloads.';

ManualRoute _openDashByHand(Release r) => (
  url: releasePage(kOpenDashRepo, release: r),
  hint: openDashFileHint,
  canPickApk: true,
);

/// Empties the downloads directory. Only one operation runs at a time, so
/// whatever is in it is left over from one that has ended.
Future<void> clearDownloads(Directory dir) async {
  if (!dir.existsSync()) return;
  for (final f in dir.listSync()) {
    await f.delete(recursive: true).catchError((_) => f);
  }
}

/// The work folders this app makes in [temp] (each step deletes its own),
/// with the downloads folder's contents.
const _tempPrefixes = ['app-install', 'live', 'opendash-'];

/// At launch: what a kill mid-step left in [temp], a day old. Android
/// clears the folder only on an update of this app.
Future<int> sweepStaleTemp(Directory temp, {DateTime? now}) async {
  final before = (now ?? DateTime.now()).subtract(const Duration(days: 1));
  final downloads = Directory('${temp.path}/downloads');
  var swept = 0;
  try {
    for (final e in [
      if (downloads.existsSync()) ...downloads.listSync(),
      ...temp.listSync().where((e) => _tempPrefixes.any(e.uri.pathSegments.lastWhere((s) => s.isNotEmpty).startsWith)),
    ]) {
      if (e.statSync().modified.isAfter(before)) continue;
      try {
        await e.delete(recursive: true);
        swept++;
      } catch (_) {}
    }
  } on FileSystemException {
    // Best effort: the next launch tries again.
  }
  return swept;
}

(OpStep, StepAction) _download(
  http.Client client,
  Release r,
  Directory dir,
  void Function(String) done,
  Duration idleTimeout,
) => (
  OpStep('download', 'Download ${r.version}'),
  (step, changed) async {
    await clearDownloads(dir);
    try {
      done(
        await download(
          client,
          r,
          dir,
          (sent, total) {
            step.progress = total == 0 ? null : sent / total;
            changed();
          },
          idleTimeout: idleTimeout,
          isCancelled: () => step.cancelled,
        ),
      );
    } on TimeoutException {
      throw const StepError(
        'The download stopped. Check the internet connection.',
      );
    } on IOException catch (e) {
      throw StepError(
        e is HttpException
            ? e.message
            : 'The download stopped. Check the internet connection.',
      );
    } on http.ClientException {
      throw const StepError(
        'The download stopped. Check the internet connection.',
      );
    }
  },
);

(OpStep, StepAction) _verify(
  Release r,
  String Function() path,
  Inspect inspect,
  String pin,
  String package,
) => (
  OpStep('verify', 'Check the signature'),
  (step, changed) async {
    final p = path();
    final verdict = verifyApk(
      fileSha256: await sha256OfFile(p),
      expectedSha256: r.sha256,
      info: await inspect(p),
      pinnedCert: pin,
      expectedPackage: package,
    );
    if (verdict is Rejected) {
      await File(p).delete().catchError((_) => File(p));
      throw StepError(verdict.why);
    }
  },
);

/// Download an OpenDash release, check it, then install it on the scooter.
/// [replace]: the OpenDash there is signed by another key, and is removed
/// once the download has passed its checks.
Operation githubInstallOps(
  Adb adb,
  http.Client client,
  Release r,
  Directory dir, {
  required Inspect inspect,
  required bool makeHome,
  HandoffStep? theme,
  HandoffStep? themePack,
  String? themeSent,
  HandoffStep? channel,
  HandoffStep? terms,
  HandoffStep? link,
  (OpStep, StepAction)? linkEngine,
  ComeBack? comeBack,
  Duration settle = const Duration(seconds: 3),
  Duration idleTimeout = const Duration(seconds: 30),
  String usagePingUrl = kUsagePingUrl,
  Duration usagePoll = const Duration(seconds: 2),
  int usageProofBits = kUsageProofBits,
  bool replace = false,
  ReplaceRetry? replaceRetry,
  String? host,
  DiagnosticsShell Function(String host) diagnostics = GrpcDiagnostics.new,
}) {
  late String path;
  final usage = companionUsageSteps(
    adb,
    client,
    url: usagePingUrl,
    build: r.build,
    poll: usagePoll,
    theme: themeSent,
    proofBits: usageProofBits,
  );
  return Operation(
    'Installing OpenDash ${r.version}',
    [
      _download(client, r, dir, (p) => path = p, idleTimeout),
      _verify(r, () => path, inspect, kOpenDashCertSha256, kOpenDashPackage),
      ...installSteps(
        adb,
        () => path,
        makeHome: makeHome,
        replace: replace,
        beforeLaunch: usage?.prepare,
        theme: theme,
        themePack: themePack,
        channel: channel,
        terms: terms,
        link: link,
        linkEngine: linkEngine,
        comeBack: comeBack,
        build: r.build,
        settle: settle,
        host: host,
        diagnostics: diagnostics,
      ),
    ],
    cleanup: () async {
      await usage?.abandon();
      await clearDownloads(dir);
    },
    afterwards: usage?.report,
    manual: _openDashByHand(r),
    remindsOfUpdates: true,
    replace: replaceRetry,
  );
}

const _acceptsPath = '$kOpenDashInbox/accepts.json';
const _usagePending = '$kOpenDashInbox/usage-pending.json';

/// Reads of OpenDash's answer the report makes at most, and the time it
/// gives them: the scooter model comes a moment after the stock build, the
/// theme picked here a few seconds after the start.
const _reads = 6;
const _wait = Duration(seconds: 10);

/// [prepare] is a step of the install, [report] runs after it ends
/// ([Operation.afterwards]), and [abandon] is for an install that ends
/// before [report] has started. Null when this build was given no address
/// to report to.
typedef UsageSteps = ({
  (OpStep, StepAction) prepare,
  Future<String> Function() report,
  Future<void> Function() abandon,
});

/// [prepare] runs before OpenDash is started: it removes the answer the
/// previous run of OpenDash left, so [report] can only read one written by
/// the build just installed, and leaves a marker that makes OpenDash hold its
/// own report while the phone sends it. [report] runs once the install is
/// over, without holding the rider, and says how it went for the app's log.
/// Neither can fail an install: whatever the phone does not finish, OpenDash
/// finishes by itself (a staged body it sends, or no marker and its own
/// report), and the server takes each staged body once.
///
/// [build] is the installed build when it is known: an answer naming another
/// build is not this install's.
UsageSteps? companionUsageSteps(
  Adb adb,
  http.Client client, {
  String url = kUsagePingUrl,
  int? build,
  Duration poll = const Duration(seconds: 2),
  Duration wait = _wait,
  Duration timeout = const Duration(seconds: 20),
  String? theme,
  int proofBits = kUsageProofBits,
}) {
  if (url.isEmpty) return null;
  // The old answer is gone (or there never was one), so [report] may run.
  var fresh = false;
  // The `preparing` marker made at [created] is on the scooter and nothing
  // of ours has replaced it.
  var holding = false;
  var created = 0;
  var reporting = false;

  // Only our own marker: a later install may have left its own by now.
  Future<void> lift() async {
    if (!holding) return;
    holding = false;
    try {
      await adb.shell(
        'grep -q \'"created":$created\' $_usagePending && rm -f $_usagePending $_usagePending.part',
      );
    } catch (_) {
      // The link is gone: OpenDash ignores a marker older than ten minutes.
    }
  }

  Map<String, Object?> preparing() {
    created = DateTime.now().millisecondsSinceEpoch;
    return {'preparing': true, 'created': created};
  }

  Future<void> stage(Map<String, Object?> marker) async {
    final dir = await Directory.systemTemp.createTemp('opendash-usage-');
    try {
      final local = File('${dir.path}/usage-pending.json');
      await local.writeAsString(jsonEncode(marker));
      await adb.push(local.path, '$_usagePending.part');
      final moved = await adb.shell('mv $_usagePending.part $_usagePending');
      if (moved.exitCode != 0) throw StateError('the scooter refused the move');
    } finally {
      await dir.delete(recursive: true).catchError((_) => dir);
    }
  }

  Future<String> send() async {
    if (!fresh) return 'not prepared, OpenDash reports it';
    final clock = Stopwatch()..start();
    Map<String, Object?>? payload;
    String? codeWeek;
    // OpenDash has said it uses the theme sent: a theme it names after that
    // was picked on the scooter, and is the one to report.
    var themeTaken = theme == null;
    for (var read = 1; ; read++) {
      final accepts = parseAccepts(
        (await adb.shell('cat $_acceptsPath').timeout(wait)).output,
      );
      if (accepts != null && (build == null || accepts.installed == build)) {
        final usage = accepts.usage;
        // No `usage`: an OpenDash from before the handoff, which reports by
        // itself. Off, already counted, or another server: nothing to send.
        if (usage == null ||
            usage['enabled'] != true ||
            usage['counted'] == true ||
            usage['url'] != url) {
          return 'nothing to send';
        }
        // A first install had no folder to leave the marker in before the
        // start; OpenDash has made it by now.
        if (!holding) {
          await stage(preparing());
          holding = true;
        }
        final p = usage['payload'];
        if (p is Map && p['stock'] is String && p['stock'] != '') {
          payload = p.cast<String, Object?>();
          codeWeek = usage['wcode_week'] is String ? usage['wcode_week'] as String : null;
          if (p['theme'] == theme) themeTaken = true;
          // The scooter says what model it is a moment after the stock build
          // is known (19 % of first reports on MoveOS 5 had none, to
          // 2026-11-30), and the theme picked here reaches OpenDash a few
          // seconds after it starts: both are waited for, within the cap,
          // so the first report does not count a Classic that was never kept.
          final named = p['model'] is String && p['model'] != '';
          if (themeTaken && named) break;
        }
      }
      if (read >= _reads || clock.elapsed + poll > wait) break;
      await Future<void>.delayed(poll);
    }
    if (payload == null) return 'no answer from OpenDash, it reports it';

    final week = usageIsoWeek(DateTime.now().toUtc());
    final ping = usagePing(payload, week, codeWeek: codeWeek);
    final body = jsonEncode({'ping': ping, 'n': await usageProofAsync(ping, bits: proofBits)});
    await stage({'body': body, 'week': week, 'accepted': false});
    holding = false;

    int status;
    try {
      status = (await client
              .post(
                Uri.parse(url),
                headers: const {
                  'content-type': 'application/json',
                  'user-agent': 'OpenDash',
                },
                body: body,
              )
              .timeout(timeout))
          .statusCode;
    } catch (e) {
      return 'not sent (${e.runtimeType}), staged for OpenDash';
    }
    if (!acceptedUsageStatus(status)) return 'refused ($status), staged for OpenDash';
    await stage({'body': body, 'week': week, 'accepted': true});
    return 'sent ($status)';
  }

  return (
    prepare: (
      OpStep('usage_prepare', 'Prepare the install report'),
      (step, changed) async {
        try {
          // Not created here: a folder the shell makes under Android/data
          // before OpenDash has run can be one OpenDash can't write to.
          if ((await adb.shell('[ -d $kOpenDashInbox ]')).exitCode != 0) {
            fresh = true;
            return;
          }
          if ((await adb.shell('rm -f $_acceptsPath')).exitCode != 0) {
            throw const StepError('The scooter refused.');
          }
          await stage(preparing());
          fresh = true;
          holding = true;
        } catch (_) {
          fresh = false;
          throw const StepWarning(
            "Couldn't prepare the install report. OpenDash will report this install itself.",
          );
        }
      },
    ),
    report: () async {
      reporting = true;
      try {
        return 'install report: ${await send()}';
      } catch (e) {
        return 'install report: stopped (${e.runtimeType}), OpenDash reports it';
      } finally {
        await lift();
      }
    },
    abandon: () async {
      if (!reporting) await lift();
    },
  );
}

/// Download an OpenDash release, check it, and leave it in OpenDash's inbox
/// on the scooter for OpenDash to check again and offer. The APK goes first,
/// the release file last: OpenDash ignores the inbox until the release file
/// is there, so a half-sent update is never picked up.
///
/// [manual]: the rider asked for it. OpenDash lets only such a send undo a
/// skip made on the dashboard.
Operation sendToScooterOps(
  Adb adb,
  http.Client client,
  Release r,
  Directory dir, {
  required Inspect inspect,
  required bool manual,
  Duration idleTimeout = const Duration(seconds: 30),
}) {
  late String path;
  return Operation(
    'Sending OpenDash ${r.version} to the scooter',
    [
      _download(client, r, dir, (p) => path = p, idleTimeout),
      _verify(r, () => path, inspect, kOpenDashCertSha256, kOpenDashPackage),
      (
        OpStep('send', 'Send it to the scooter'),
        (step, changed) => stageInInbox(adb, path, r, dir, manual: manual, step: step, changed: changed),
      ),
    ],
    cleanup: () => clearDownloads(dir),
    manual: _openDashByHand(r),
    remindsOfUpdates: true,
  );
}

/// The release file OpenDash reads beside an APK it is handed.
Map<String, Object?> inboxReleaseJson(Release r, {required bool manual}) => {
  'version': r.version,
  'build': r.build,
  'apk': r.apkName,
  'sha256': r.sha256,
  'notes': r.notes,
  'published': r.published,
  'manual': manual,
};

/// Leaves the checked APK at [apkPath] in OpenDash's inbox with its release
/// file, and tells OpenDash to look. The foreground send and the background
/// one do exactly this. [dir] holds the release file on its way.
Future<void> stageInInbox(Adb adb, String apkPath, Release r, Directory dir,
    {required bool manual, required OpStep step, required void Function() changed}) async {
  const inbox = '$kOpenDashInbox/incoming';
  await shellStep(adb, 'rm -rf $inbox && mkdir -p $inbox')(step, changed);
  await adb.push(
    apkPath,
    '$inbox/${r.apkName}.part',
    onProgress: (sent, total) {
      step.progress = total == 0 ? null : sent / total;
      changed();
    },
  );
  step.progress = null;
  await shellStep(adb, 'mv $inbox/${r.apkName}.part $inbox/${r.apkName}')(step, changed);
  final json = File('${dir.path}/opendash-release.json');
  await json.writeAsString(jsonEncode(inboxReleaseJson(r, manual: manual)));
  await adb.push(json.path, '$inbox/opendash-release.json.part');
  await shellStep(adb, 'mv $inbox/opendash-release.json.part $inbox/opendash-release.json')(step, changed);
  await askOpenDashToLook(adb);
}

/// Download a companion release, check it against the companion's own key,
/// then hand it to Android's installer, which asks the rider.
Operation companionUpdateOps(
  http.Client client,
  Release r,
  Directory dir, {
  required Inspect inspect,
  required String pinnedCert,
  required Future<void> Function(String path) handOff,
}) {
  late String path;
  return Operation(
    'Updating this app to ${r.version}',
    [
      _download(client, r, dir, (p) => path = p, const Duration(seconds: 30)),
      _verify(r, () => path, inspect, pinnedCert, kCompanionPackage),
      // Android's installer has its own copy once handOff returns.
      (
        OpStep('handoff', 'Open the installer'),
        (step, changed) => handOff(path),
      ),
    ],
    cleanup: () => clearDownloads(dir),
    manual: _companionByHand(r),
    onScooter: false,
  );
}
