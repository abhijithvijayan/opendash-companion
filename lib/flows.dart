import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'adb/adb.dart';
import 'adb/adb_api.g.dart';
import 'releases/release.dart';
import 'releases/verify.dart';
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

const ManualRoute _companionByHand = (
  url: 'https://github.com/$kCompanionRepo/releases/latest',
  hint: 'You can also download the latest release from GitHub and install it yourself.',
);

/// Install from a file checks a picked APK against the release key too.
const ManualRoute _openDashByHand = (
  url: 'https://github.com/$kOpenDashRepo/releases/latest',
  hint: 'You can also download the APK from GitHub, then use Install from a file here.',
);

/// Empties the downloads directory. Only one operation runs at a time, so
/// whatever is in it is left over from one that has ended.
Future<void> clearDownloads(Directory dir) async {
  if (!dir.existsSync()) return;
  for (final f in dir.listSync()) {
    await f.delete(recursive: true).catchError((_) => f);
  }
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
Operation githubInstallOps(
  Adb adb,
  http.Client client,
  Release r,
  Directory dir, {
  required Inspect inspect,
  required bool makeHome,
  HandoffStep? theme,
  String? themeSent,
  HandoffStep? channel,
  ComeBack? comeBack,
  Duration settle = const Duration(seconds: 3),
  Duration idleTimeout = const Duration(seconds: 30),
  String usagePingUrl = kUsagePingUrl,
  Duration usagePoll = const Duration(seconds: 2),
}) {
  late String path;
  final usage = companionUsageSteps(
    adb,
    client,
    url: usagePingUrl,
    build: r.build,
    poll: usagePoll,
    theme: themeSent,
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
        beforeLaunch: usage?.prepare,
        theme: theme,
        channel: channel,
        comeBack: comeBack,
        build: r.build,
        settle: settle,
      ),
      ?usage?.report,
    ],
    cleanup: () async {
      await usage?.abandon();
      await clearDownloads(dir);
    },
    manual: _openDashByHand,
  );
}

const _acceptsPath = '$kOpenDashInbox/accepts.json';

/// Reads of a sendable answer the first report waits for the model:
/// about ten seconds at the usual poll.
const _modelWait = 5;
const _usagePending = '$kOpenDashInbox/usage-pending.json';

/// The two steps that report an install from the phone's connection, and
/// [abandon] for an install that ends before [report] has run. Null when
/// this build was given no address to report to.
typedef UsageSteps = ({
  (OpStep, StepAction) prepare,
  (OpStep, StepAction) report,
  Future<void> Function() abandon,
});

/// [prepare] runs before OpenDash is started: it removes the answer the
/// previous run of OpenDash left, so [report] can only read one written by
/// the build just installed, and leaves a marker that makes OpenDash hold its
/// own report while the phone sends it. [report] runs after the start.
/// Neither can fail an install: a problem is a warning, and OpenDash reports
/// by itself later.
///
/// [build] is the installed build when it is known: an answer naming another
/// build is not this install's.
UsageSteps? companionUsageSteps(
  Adb adb,
  http.Client client, {
  String url = kUsagePingUrl,
  int? build,
  Duration poll = const Duration(seconds: 2),
  Duration timeout = const Duration(seconds: 20),
  String? theme,
}) {
  if (url.isEmpty) return null;
  // The old answer is gone (or there never was one), so [report] may run.
  var fresh = false;
  // The `preparing` marker is on the scooter and nothing has replaced it.
  var holding = false;

  Future<void> abandon() async {
    if (!holding) return;
    holding = false;
    try {
      await adb.shell('rm -f $_usagePending $_usagePending.part');
    } catch (_) {
      // The link is gone: OpenDash ignores a marker older than ten minutes.
    }
  }

  Map<String, Object?> preparing() => {
    'preparing': true,
    'created': DateTime.now().millisecondsSinceEpoch,
  };

  Future<void> stage(Map<String, Object?> marker) async {
    final dir = await Directory.systemTemp.createTemp('opendash-usage-');
    try {
      final local = File('${dir.path}/usage-pending.json');
      await local.writeAsString(jsonEncode(marker));
      await adb.push(local.path, '$_usagePending.part');
      final moved = await adb.shell('mv $_usagePending.part $_usagePending');
      if (moved.exitCode != 0) throw const StepError('The scooter refused.');
    } finally {
      await dir.delete(recursive: true).catchError((_) => dir);
    }
  }

  Future<void> report(OpStep step) async {
    if (!fresh) return;
    Map<String, Object?>? payload;
    // Reads that had a payload to send.
    var usable = 0;
    for (var attempt = 0; attempt < 20; attempt++) {
      if (step.cancelled) throw const StepError('Stopped.');
      final accepts = parseAccepts((await adb.shell('cat $_acceptsPath')).output);
      if (accepts != null && (build == null || accepts.installed == build)) {
        final usage = accepts.usage;
        // No `usage`: an OpenDash from before the handoff, which reports by
        // itself. Off, already counted, or another server: nothing to send.
        if (usage == null ||
            usage['enabled'] != true ||
            usage['counted'] == true ||
            usage['url'] != url) {
          return;
        }
        // A first install had no folder to leave the marker in before the
        // start; OpenDash has made it by now.
        if (!holding) {
          holding = true;
          await stage(preparing());
        }
        final p = usage['payload'];
        if (p is Map && p['stock'] is String && p['stock'] != '') {
          payload = p.cast<String, Object?>();
          usable++;
          // The scooter says what model it is a moment after the stock build
          // is known: waited for a little (19 % of first reports on MoveOS 5
          // had none, to 2026-11-30), not for as long as the theme, since
          // some scooters never say it.
          final named = p['model'] is String && p['model'] != '';
          // The theme picked here reaches OpenDash a few seconds after it
          // starts: the first report waits for it, so it does not count a
          // Classic that was never kept. Past the wait it goes as it is.
          if ((theme == null || p['theme'] == theme) && (named || usable > _modelWait)) break;
        }
      }
      await Future<void>.delayed(poll);
    }
    if (payload == null) {
      throw const StepWarning(
        'OpenDash will report this install when the scooter is online.',
      );
    }
    if (step.cancelled) throw const StepError('Stopped.');

    final week = usageIsoWeek(DateTime.now().toUtc());
    final ping = usagePing(payload, week);
    final body = jsonEncode({'ping': ping, 'n': await usageProofAsync(ping)});
    await stage({'body': body, 'week': week, 'accepted': false});
    holding = false;

    const saved = StepWarning(
      'The request is saved on the scooter; OpenDash will retry it when online.',
    );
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
    } catch (_) {
      throw saved;
    }
    if (!acceptedUsageStatus(status)) throw saved;
    await stage({'body': body, 'week': week, 'accepted': true});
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
          fresh = true;
          holding = true;
          await stage(preparing());
        } catch (_) {
          fresh = false;
          await abandon();
          throw const StepWarning(
            "Couldn't prepare the install report. OpenDash will report this install itself.",
          );
        }
      },
    ),
    report: (
      OpStep('usage', 'Report this install'),
      (step, changed) async {
        try {
          await report(step);
        } on StepWarning {
          rethrow;
        } on StepError {
          rethrow;
        } catch (_) {
          throw const StepWarning(
            'OpenDash will retry reporting this install when it can reach the server.',
          );
        } finally {
          await abandon();
        }
      },
    ),
    abandon: abandon,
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
  const inbox = '$kOpenDashInbox/incoming';
  return Operation(
    'Sending OpenDash ${r.version} to the scooter',
    [
      _download(client, r, dir, (p) => path = p, idleTimeout),
      _verify(r, () => path, inspect, kOpenDashCertSha256, kOpenDashPackage),
      (
        OpStep('send', 'Send it to the scooter'),
        (step, changed) async {
          await shellStep(adb, 'rm -rf $inbox && mkdir -p $inbox')(
            step,
            changed,
          );
          await adb.push(
            path,
            '$inbox/${r.apkName}.part',
            onProgress: (sent, total) {
              step.progress = total == 0 ? null : sent / total;
              changed();
            },
          );
          step.progress = null;
          await shellStep(
            adb,
            'mv $inbox/${r.apkName}.part $inbox/${r.apkName}',
          )(step, changed);
          final json = File('${dir.path}/opendash-release.json');
          await json.writeAsString(
            jsonEncode({
              'version': r.version,
              'build': r.build,
              'apk': r.apkName,
              'sha256': r.sha256,
              'notes': r.notes,
              'published': r.published,
              'manual': manual,
            }),
          );
          await adb.push(json.path, '$inbox/opendash-release.json.part');
          await shellStep(
            adb,
            'mv $inbox/opendash-release.json.part $inbox/opendash-release.json',
          )(step, changed);
        },
      ),
    ],
    cleanup: () => clearDownloads(dir),
    manual: _openDashByHand,
  );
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
    manual: _companionByHand,
  );
}
