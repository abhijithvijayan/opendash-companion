import 'dart:async';

import '../adb/adb.dart';
import '../adb/adb_api.g.dart';
import '../state/prefs.dart';
import 'apk_signer.dart';
import 'app_install.dart' show validPackageName;
import 'package_batch.dart';
import 'catalog.dart';
import 'catalog_format.dart' show flaggedFor;
import 'diagnostics.dart';
import 'firmware_block_cleanup.dart';
import 'firmware_block_status.dart';
import 'notices.dart';
import 'helper.dart';
import 'link_engine.dart';
import 'ids.dart';
import 'known_apps.dart';
import 'parse.dart';
import 'pm_errors.dart';

enum StepState { waiting, running, done, warning, failed, cancelled }

class OpStep {
  OpStep(this.id, this.label, {this.endsConnection = false});

  final String id;
  final String label;
  final bool endsConnection;
  StepState state = StepState.waiting;
  String? detail;

  /// 0..1 while bytes are moving, else null.
  double? progress;

  /// How long it ran, and what the adb layer or the installer said when it
  /// failed: for the app's log, never shown.
  Duration? took;
  String? cause;

  Operation? _op;

  /// The rider asked to stop. A long step (a download) polls this to bail
  /// promptly instead of running to completion before the next-step check.
  bool get cancelled => _op?.cancelled ?? false;

  OpStep copy() => OpStep(id, label, endsConnection: endsConnection)
    ..state = state
    ..detail = detail
    ..progress = progress
    ..took = took
    ..cause = cause;
}

/// A step's work. Throw [StepError] to fail it, [StepWarning] to warn and go on.
typedef StepAction = Future<void> Function(
  OpStep step,
  void Function() changed,
);

class StepError implements Exception {
  const StepError(this.message);
  final String message;
}

/// A send whose link to the scooter was dead and did not come back: the
/// progress screen offers Reconnect beside it.
const kLostScooter = 'The phone lost the scooter. Reconnect, then send again.';

class StepWarning implements Exception {
  const StepWarning(this.message);
  final String message;
}

typedef ManualRoute = ({String url, String hint, bool canPickApk});

/// What an install of OpenDash puts in place of a copy signed by another
/// key: the official build, the rider's own over the official one, or the
/// rider's own over someone else's.
enum ReplaceKind { official, yoursOverOfficial, yours }

typedef ReplaceRetry = ({Operation Function() op, ReplaceKind kind});

/// What an install does about the OpenDash already on the scooter.
enum ReplaceDecision {
  /// None there, or one signed by the same key: install over it.
  none,

  /// One signed by another key: Android won't update it, so the rider is
  /// asked to have it removed first.
  ask,

  /// A key couldn't be read: the install goes ahead, and Android's answer
  /// says ([failedOnKey]).
  androidDecides,
}

/// [apk]: the certificate digests of the APK to install; [installed]: those
/// of the OpenDash on the scooter, null when unread.
ReplaceDecision replaceDecision({
  required bool present,
  List<String>? apk,
  List<String>? installed,
}) {
  if (!present) return ReplaceDecision.none;
  if (apk == null || installed == null || installed.isEmpty) {
    return ReplaceDecision.androidDecides;
  }
  return installed.any(apk.contains)
      ? ReplaceDecision.none
      : ReplaceDecision.ask;
}

/// [replaceDecision] for an official release, whose key the install checks:
/// by what the status read of the OpenDash there.
ReplaceDecision replaceDecisionForRelease({
  required bool present,
  SignerCheck? signer,
}) => !present
    ? ReplaceDecision.none
    : switch (signer) {
        SignerCheck.mismatch => ReplaceDecision.ask,
        SignerCheck.genuine => ReplaceDecision.none,
        _ => ReplaceDecision.androidDecides,
      };

/// OpenDash's release key as the signer readers give it.
String get openDashCertDigest =>
    kOpenDashCertSha256.toLowerCase().replaceAll(':', '');

const kReplaceStepId = 'replace';

/// Android refused to install OpenDash because one signed by another key is
/// there.
bool failedOnKey(List<OpStep> steps) => steps.any(
  (s) =>
      s.id == 'install' &&
      s.state == StepState.failed &&
      s.detail == kInstallKeyDiffers,
);

/// How a replace ended, for the app's log: step ids only.
String replaceOutcome(List<OpStep> steps) {
  final cancelled = steps
      .where((s) => s.state == StepState.cancelled)
      .firstOrNull;
  if (cancelled != null) return 'cancelled at ${cancelled.id}';
  final failed = steps.where((s) => s.state == StepState.failed).firstOrNull;
  if (failed == null) return 'replaced';
  final removed = steps.any(
    (s) => s.id == kReplaceStepId && s.state == StepState.done,
  );
  return 'failed at ${failed.id}${removed && failed.id != kReplaceStepId ? ', the old one removed' : ''}';
}

/// A file left in OpenDash's inbox with an install (`inbox_handoff.dart`:
/// the theme, the update channel), and whether it goes before OpenDash is
/// started or after.
typedef HandoffStep = ({(OpStep, StepAction) step, bool beforeLaunch});

class Operation {
  Operation(
    this.title,
    List<(OpStep, StepAction)> plan, {
    this.cleanup,
    this.manual,
    this.afterwards,
    this.remindsOfUpdates = false,
    this.doneNote,
    this.viewLivePreview = false,
    this.replace,
    this.onScooter = true,
  }) : steps = [for (final p in plan) p.$1],
       _actions = [for (final p in plan) p.$2] {
    for (final s in steps) {
      s._op = this;
    }
  }

  final String title;

  /// False for work done on the phone alone (this app's own update): the
  /// progress screen then names no scooter.
  final bool onScooter;

  /// Run once the steps are over, whether they finished or failed.
  final Future<void> Function()? cleanup;

  /// Where to get the same release by hand when this fails, and what to do
  /// with it there, if there is such a way.
  final ManualRoute? manual;

  /// Puts OpenDash on the scooter: once it has, the rider is asked to let
  /// this phone tell them of updates, since the scooter can't look itself.
  final bool remindsOfUpdates;

  /// Shown once every step has gone through. Never written to the app's
  /// log, so it may name what the rider chose.
  final String? doneNote;

  /// Offer the read-only live scooter screen after a successful theme trial
  /// send, without making the rider find it again in the Themes page.
  final bool viewLivePreview;

  /// The same install with the OpenDash there removed first, offered when
  /// Android refused this one for its key ([failedOnKey]).
  final ReplaceRetry? replace;

  /// Work that follows an operation whose steps all went through, without
  /// holding the rider: started before [cleanup], never shown, and never
  /// cancelled. It returns a line for the app's log.
  final Future<String> Function()? afterwards;

  /// [afterwards], once started.
  Future<String>? background;

  /// What a stop did, set by [cleanup] (a send withdrawn, or one OpenDash
  /// had already taken); shown once the operation has stopped.
  String? cancelNote;

  final List<OpStep> steps;
  final List<StepAction> _actions;

  /// The work of step [i], to run it as part of another operation.
  StepAction actionAt(int i) => _actions[i];

  bool _cancelled = false;
  final _stop = Completer<void>();

  /// The rider asked to stop. [run] records the running step as cancelled at
  /// once and runs no other; the step's own work is left to notice
  /// [OpStep.cancelled] and end, and its outcome is not recorded.
  bool get cancelled => _cancelled;
  void cancel() {
    _cancelled = true;
    if (!_stop.isCompleted) _stop.complete();
  }

  bool get failed => steps.any((s) => s.state == StepState.failed);

  /// Snapshots of every step after each change; the last one is final.
  Stream<List<OpStep>> run() {
    final out = StreamController<List<OpStep>>();
    void emit() {
      if (!out.isClosed) out.add([for (final s in steps) s.copy()]);
    }

    () async {
      emit();
      for (var i = 0; i < steps.length; i++) {
        if (_cancelled) break;
        final step = steps[i];
        step.state = StepState.running;
        emit();
        final clock = Stopwatch()..start();
        try {
          await Future.any([
            _actions[i](step, emit),
            _stop.future.then<void>((_) => throw const _Stopped()),
          ]);
          step.state = StepState.done;
        } on _Stopped {
          step.state = StepState.cancelled;
        } on StepWarning catch (w) {
          step.state = StepState.warning;
          step.detail = w.message;
        } on StepError catch (e) {
          step.state = StepState.failed;
          step.detail = e.message;
        } on InstallFailure catch (e) {
          step.state = StepState.failed;
          step.detail = explainInstallFailure(e.raw);
          step.cause = 'InstallFailure: ${_firstLine(e.raw)}';
        } on AdbFailure catch (e) {
          step.state = StepState.failed;
          step.detail = e.message;
          step.cause = e.cause;
        } catch (e) {
          step.state = StepState.failed;
          step.detail = 'Something went wrong: $e';
          step.cause = '${e.runtimeType}';
        }
        step.took = clock.elapsed;
        // A step that ended as the rider cancelled (the link was dropped
        // mid-step) reads as cancelled, not as an error or as done.
        if (_cancelled) {
          step.state = StepState.cancelled;
          step.detail = null;
        }
        step.progress = null;
        emit();
        if (step.state == StepState.failed ||
            step.state == StepState.cancelled) {
          break;
        }
      }
      if (!_cancelled && !failed) background = afterwards?.call();
      try {
        await cleanup?.call();
      } catch (_) {
        // Cleanup is best effort: it never turns a finished step into a failure.
      }
      await out.close();
    }();
    return out.stream;
  }
}

class _Stopped implements Exception {
  const _Stopped();
}

String _firstLine(String s) => s.trim().split('\n').first;

StepAction shellStep(Adb adb, String cmd) => (step, changed) async {
  final r = await adb.shell(cmd);
  if (r.exitCode != 0) {
    throw StepError(
      _firstLine(r.output).isEmpty
          ? 'The scooter refused: $cmd'
          : _firstLine(r.output),
    );
  }
};

StepAction _soft(Adb adb, String cmd, String warning, {Duration within = const Duration(seconds: 20)}) => (step, changed) async {
  final ShellReply r;
  try {
    r = await adb.shell(cmd).timeout(within);
  } on TimeoutException {
    throw StepWarning(warning);
  }
  if (r.exitCode != 0 ||
      r.output.contains('Error') ||
      r.output.contains('Exception')) {
    throw StepWarning(warning);
  }
};

/// The display's state from `dumpsys power`: Awake, Asleep or Dozing, or null
/// when the line is missing.
String? parseWakefulness(String dumpsys) =>
    RegExp(r'mWakefulness=(\w+)').firstMatch(dumpsys)?.group(1);

/// The head unit stays awake while powered, so a screen woken here stays lit
/// until Ola's own sleep path turns it off (14 min after an install on a
/// locked scooter). Only an awake screen is woken (to clear the screensaver
/// or the Kanzi halt), or one whose state could not be read.
Future<void> _wakeIfAwake(Adb adb) async {
  final r = await adb.shell('dumpsys power | grep mWakefulness=');
  final state = r.exitCode == 0 ? parseWakefulness(r.output) : null;
  if (state == 'Asleep' || state == 'Dozing') return;
  await adb.shell('input keyevent KEYCODE_WAKEUP');
}

/// Wake an awake display (`_wakeIfAwake`), force-stop, then relaunch. Via the HOME intent Android hands the app a fresh Surface,
/// which clears the Kanzi white-screen halt; otherwise start the activity directly.
/// [stop] false: the app was stopped already, and Android may have started
/// it again as the home app since; that run is brought forward, not killed.
///
/// [handoff]: the ids of the inbox files written just after this start,
/// told to OpenDash on the start intent ([kHandoffExtra]).
StepAction _launch(
  Adb adb, {
  required String package,
  required String activity,
  required bool viaHome,
  bool stop = true,
  List<String> handoff = const [],
}) => (step, changed) async {
  await _wakeIfAwake(adb);
  if (stop) await adb.shell('am force-stop $package');
  final extra = handoff.isEmpty
      ? ''
      : ' --es $kHandoffExtra ${handoff.join(',')}';
  final r = await adb.shell(
    viaHome
        ? 'am start -a android.intent.action.MAIN -c android.intent.category.HOME$extra'
        : 'am start ${stop ? '-S ' : ''}-W -n $activity$extra',
  );
  if (r.output.contains('Error') || r.output.contains('Exception')) {
    throw StepError(_firstLine(r.output));
  }
};

/// Waits for a scooter that stopped answering to accept this phone again:
/// true once it does, false when it didn't in the time allowed or [stop]
/// (asked between tries) said to give up.
typedef ComeBack = Future<bool> Function(bool Function() stop);

const kInstallingOnScooter = 'Installing on the scooter…';
const kInstalledThroughRestart =
    'Installed (the scooter restarted during the install)';
const kInstalledAfterDrop =
    'Installed (the scooter stopped answering for a while during the install)';
const kInstallCutShort =
    'The scooter stopped answering during the install, and OpenDash was not installed. Try again.';

/// Seconds since the scooter started, from `/proc/uptime`; null when it
/// can't be read. A smaller number later means it restarted in between.
Future<double?> readUptime(Adb adb) async {
  try {
    final r = await adb.shell('cat /proc/uptime');
    if (r.exitCode != 0) return null;
    return double.tryParse(r.output.trim().split(RegExp(r'\s+')).first);
  } on AdbFailure {
    return null;
  }
}

/// Streams the APK to the installer. With [comeBack] and [build] (the build
/// in the APK), an install whose answer was lost is not failed at once: the
/// head unit's system process can die while it installs, the scooter
/// restarts, and the install has often gone through. So the step waits for
/// the scooter, reads what is installed, and goes on if it is this build.
///
/// The scooter's uptime, read before and after, tells a restart from a link
/// that only stalled (a transfer stuck at 95% for two minutes, 2026-12-06,
/// with the scooter up all along). Only after a stall, with nothing
/// installed, is the install tried once more: the same try went through in
/// 28 s. One that a restart cut short is not, as the next may be too.
StepAction _install(
  Adb adb,
  String Function() apkPath, {
  ComeBack? comeBack,
  int? build,
  Duration settle = const Duration(seconds: 3),
  int retries = 1,
}) => (step, changed) async {
  const dumpsys = 'dumpsys package $kOpenDashPackage';
  final recoverable = comeBack != null && build != null;
  // An install of the build already there leaves the build number as it was:
  // only this time tells it from an install that never happened.
  final before = recoverable
      ? parseLastUpdateTime((await adb.shell(dumpsys)).output)
      : null;
  final upBefore = recoverable ? await readUptime(adb) : null;
  final causes = <String>[];
  var helperCleared = false;
  for (var attempt = 0; ; attempt++) {
    try {
      await adb.install(
        apkPath(),
        const ['-r', '-g'],
        onProgress: (sent, total) {
          // Every byte sent is not an install done: the scooter still has to
          // check and unpack it, which takes it up to a minute.
          final sentAll = total > 0 && sent >= total;
          step.progress = sentAll || total == 0 ? null : sent / total;
          step.detail = sentAll ? kInstallingOnScooter : null;
          changed();
        },
      );
      step.detail = helperCleared ? kForeignHelperRemoved : null;
      if (causes.isNotEmpty) step.cause = '${causes.join('; ')}; tried again';
      return;
    } catch (e) {
      // A clone's helper under OpenDash Helper's name holds the permission
      // OpenDash declares, and Android refuses OpenDash beside it
      // (INSTALL_FAILED_DUPLICATE_PERMISSION, seen with a debug-signed clone
      // 2026-12-22). It is removed once, as the helper step removes one.
      if (!helperCleared &&
          e is InstallFailure &&
          duplicatePermissionOwner(e.raw) == kHelperPackage &&
          await _foreignHelperRemoved(adb, apkPath())) {
        helperCleared = true;
        causes.add('removed a helper signed by another key');
        step.detail = kForeignHelperRemoved;
        changed();
        continue;
      }
      final answerLost = switch (e) {
        AdbFailure(:final linkWasUp) => linkWasUp,
        InstallFailure(:final raw) => installAnswerLost(raw),
        TimeoutException() => true,
        _ => false,
      };
      if (!recoverable || !answerLost || step.cancelled) rethrow;
      final cause = e is AdbFailure ? (e.cause ?? e.message) : '$e';
      step.cause = [...causes, cause].join('; ');
      step.progress = null;
      step.detail = cause.startsWith('stalled')
          ? 'The transfer stalled. Waiting for the scooter…'
          : 'The scooter stopped answering. Waiting for it to come back…';
      changed();

      const stopped = StepError('Stopped.');
      const notBack = StepError(
        "The scooter stopped answering during the install and hasn't come back yet. "
        'Reconnect once its screen is on again, then check whether OpenDash is installed.',
      );
      Future<void> wait() async {
        if (!await comeBack(() => step.cancelled)) {
          throw step.cancelled ? stopped : notBack;
        }
      }

      await wait();
      final upAfter = await readUptime(adb);
      final restarted = upBefore == null || upAfter == null
          ? null
          : upAfter < upBefore;
      causes.add(
        '$cause; scooter restarted: ${switch (restarted) {
          true => 'yes',
          false => 'no',
          null => 'unknown',
        }}',
      );
      step.cause = causes.join('; ');
      step.detail = 'The scooter is back. Checking what it installed…';
      changed();
      // adb answers well before Android's package manager does after a restart.
      bool? installed;
      for (var check = 0; check < 40 && installed == null; check++) {
        if (step.cancelled) throw stopped;
        String out;
        try {
          out = (await adb.shell(dumpsys)).output;
        } on AdbFailure {
          await wait();
          continue;
        }
        final now = parseDumpsysVersion(out);
        if (now.versionCode != null) {
          installed =
              now.versionCode == build && parseLastUpdateTime(out) != before;
        } else if (out.contains('Unable to find package')) {
          installed = false;
        } else {
          await Future<void>.delayed(settle);
        }
      }
      if (installed == null) throw notBack;
      if (installed) {
        step.detail = restarted == true
            ? kInstalledThroughRestart
            : kInstalledAfterDrop;
        return;
      }
      if (restarted == false && attempt < retries) {
        if (step.cancelled) throw stopped;
        step.detail = 'The scooter stayed on. Trying the install again…';
        changed();
        continue;
      }
      throw StepError(
        restarted == true
            ? 'The scooter restarted during the install, and OpenDash was not installed. Try again.'
            : kInstallCutShort,
      );
    }
  }
};

/// Tells a running OpenDash this app is about to stop it and install over
/// it, so its screen says so. True when it answered that it did; an
/// OpenDash too old to know, stopped, or not in front says nothing.
Future<bool> tellOpenDashUpdating(
  Adb adb, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  try {
    final r = await adb
        .shell(
          'timeout 4 am broadcast -a $kUpdatingAction -n $kOpenDashQueryReceiver',
        )
        .timeout(timeout);
    return parseBroadcastAnswer(r.output)?['shown'] == true;
  } catch (_) {
    return false;
  }
}

/// Asks OpenDash to look in its inbox now. Nothing depends on it: OpenDash
/// also looks by itself every 30 s.
Future<void> askOpenDashToLook(
  Adb adb, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  try {
    await adb
        .shell(
          'timeout 4 am broadcast -a $kLookInboxAction -n $kOpenDashQueryReceiver',
        )
        .timeout(timeout);
  } catch (_) {}
}

/// OpenDash, then the helper, are told first, so OpenDash going away reads
/// as an update, not a crash: OpenDash's own screen says so for [shown]
/// before the stop, which on a scooter without the helper is all the rider
/// sees. A stop that fails ends the update it was told of.
StepAction _stopForUpdate(
  Adb adb, {
  Duration shown = const Duration(seconds: 2),
}) {
  final stop = shellStep(adb, 'am force-stop $kOpenDashPackage');
  return (step, changed) async {
    if (await tellOpenDashUpdating(adb)) await Future<void>.delayed(shown);
    await tellHelper(adb, 'start', expectMs: kHelperExpectMs);
    try {
      await stop(step, changed);
    } catch (_) {
      await tellHelper(adb, 'failed');
      rethrow;
    }
  };
}

/// Tells the helper how the install ended: once it is done the helper opens
/// OpenDash itself if nothing else has; a failed one offers the dashboard
/// that was there, or the stock one.
StepAction _toldHelper(Adb adb, StepAction install) => (step, changed) async {
  try {
    await install(step, changed);
  } catch (_) {
    await tellHelper(adb, 'failed');
    rethrow;
  }
  await tellHelper(adb, 'done');
};

const kScreensaverAlreadyOff = 'It was already off.';

/// Read before writing: on the stock software a write to this setting makes
/// the power service rewrite a display brightness file while holding its
/// lock, and one such write was followed by a system restart mid-install.
StepAction _screensaverOff(Adb adb) {
  final put = _soft(
    adb,
    'settings put secure screensaver_enabled 0',
    "Couldn't turn off the screensaver.",
  );
  return (step, changed) async {
    final r = await adb.shell('settings get secure screensaver_enabled');
    if (r.exitCode == 0 && r.output.trim() == '0') {
      step.detail = kScreensaverAlreadyOff;
      changed();
      return;
    }
    await put(step, changed);
  };
}

(OpStep, StepAction) _homeStep(Adb adb) => (
  OpStep('home', 'Make OpenDash the home screen'),
  _soft(
    adb,
    'cmd package set-home-activity $kOpenDashActivity',
    "Couldn't make it the home screen. Pick OpenDash when the scooter asks which home app to use.",
  ),
);

/// For an OpenDash that is installed while the stock dashboard is still the
/// home screen (an install that stopped half way): the install's own home
/// step, then a start through the home screen. Here a refusal is a failure.
Operation makeHomeOps(Adb adb) {
  final (step, action) = _homeStep(adb);
  return Operation('Making OpenDash the home screen', [
    (
      step,
      (s, changed) async {
        try {
          await action(s, changed);
        } on StepWarning catch (w) {
          throw StepError(w.message);
        }
      },
    ),
    (
      OpStep('launch', 'Start OpenDash'),
      _launch(
        adb,
        package: kOpenDashPackage,
        activity: kOpenDashActivity,
        viaHome: true,
      ),
    ),
  ]);
}

Operation installOps(
  Adb adb,
  String apkPath, {
  required bool makeHome,
  Future<void> Function()? cleanup,
  Future<String> Function()? afterwards,
  (OpStep, StepAction)? beforeLaunch,
  HandoffStep? theme,
  HandoffStep? themePack,
  HandoffStep? channel,
  HandoffStep? terms,
  HandoffStep? link,
  (OpStep, StepAction)? linkEngine,
  ComeBack? comeBack,
  int? build,
  Duration settle = const Duration(seconds: 3),
  bool replace = false,
  ReplaceRetry? replaceRetry,
  String? host,
  DiagnosticsShell Function(String host) diagnostics = GrpcDiagnostics.new,
}) => Operation(
  'Installing OpenDash',
  [
    ...installSteps(
      adb,
      () => apkPath,
      makeHome: makeHome,
      replace: replace,
      beforeLaunch: beforeLaunch,
      theme: theme,
      themePack: themePack,
      channel: channel,
      terms: terms,
      link: link,
      linkEngine: linkEngine,
      comeBack: comeBack,
      build: build,
      settle: settle,
      host: host,
      diagnostics: diagnostics,
    ),
  ],
  cleanup: cleanup,
  afterwards: afterwards,
  remindsOfUpdates: true,
  replace: replaceRetry,
);

/// Removes OpenDash alone, ahead of an install signed by another key: the
/// helper is the helper step's, and the home screen and the scooter's mode
/// are left as they are (the install's own home step sets OpenDash again).
(OpStep, StepAction) removeOpenDashStep(Adb adb) => (
  OpStep(kReplaceStepId, "Remove the OpenDash that's there"),
  _pmUninstall(adb, kOpenDashPackage),
);

/// The install steps, reading the APK's path only when the install starts
/// (a download step before them supplies it). [replace]: the OpenDash there
/// is signed by another key and is removed first.
List<(OpStep, StepAction)> installSteps(
  Adb adb,
  String Function() apkPath, {
  required bool makeHome,
  bool replace = false,
  (OpStep, StepAction)? beforeLaunch,
  HandoffStep? theme,
  HandoffStep? themePack,
  HandoffStep? channel,
  HandoffStep? terms,
  HandoffStep? link,
  (OpStep, StepAction)? linkEngine,
  ComeBack? comeBack,
  int? build,
  Duration settle = const Duration(seconds: 3),
  String? host,
  DiagnosticsShell Function(String host) diagnostics = GrpcDiagnostics.new,
}) => [
  if (replace) removeOpenDashStep(adb),
  // The display density is left alone. The stock software sets it as an
  // override for the scooter's screen (e.g. 236 dpi) and re-applies it on
  // boot; OpenDash scales its canvas to the display at any density. Touching
  // it (`wm density reset` dropped the override to the much larger physical
  // density) only blew up every other app and Android's own screens.
  (OpStep('screensaver', 'Turn off the screensaver'), _screensaverOff(adb)),
  helperInstallStep(adb, apkPath),
  // OpenDash's other part: the engine of the over-the-air update link, for
  // a rider who has that on (`linkEngineStep`). Before OpenDash starts, so
  // the link it is handed below finds its engine there, VPN allowed.
  ?linkEngine,
  (OpStep('stop', 'Stop OpenDash'), _stopForUpdate(adb)),
  (
    OpStep('install', 'Install OpenDash'),
    _toldHelper(
      adb,
      _install(adb, apkPath, comeBack: comeBack, build: build, settle: settle),
    ),
  ),
  if (makeHome) _homeStep(adb),
  ?beforeLaunch,
  // The channel first: OpenDash judges a beta theme by the channel it is on
  // when it reads the theme.
  if (terms != null && terms.beforeLaunch) terms.step,
  if (channel != null && channel.beforeLaunch) channel.step,
  if (link != null && link.beforeLaunch) link.step,
  if (theme != null && theme.beforeLaunch) theme.step,
  launchStep(
    adb,
    viaHome: makeHome,
    handoff: [
      for (final h in [terms, channel, link, theme])
        if (h != null && !h.beforeLaunch) h.step.$1.id,
    ],
  ),
  if (terms != null && !terms.beforeLaunch) terms.step,
  if (channel != null && !channel.beforeLaunch) channel.step,
  if (link != null && !link.beforeLaunch) link.step,
  if (theme != null && !theme.beforeLaunch) theme.step,
  if (themePack != null) themePack.step,
  // Last: OpenDash puts its block on Ola's updates a few seconds after it
  // starts, and the check waits for it.
  if (host != null) firmwareCheckStep(host, diagnostics),
];

(OpStep, StepAction) launchStep(
  Adb adb, {
  required bool viaHome,
  bool stop = true,
  List<String> handoff = const [],
}) => (
  OpStep('launch', 'Start OpenDash'),
  _launch(
    adb,
    package: kOpenDashPackage,
    activity: kOpenDashActivity,
    viaHome: viaHome,
    stop: stop,
    handoff: handoff,
  ),
);

Operation launchOps(Adb adb, {required bool viaHome}) =>
    Operation('Starting OpenDash', [launchStep(adb, viaHome: viaHome)]);

/// Brings the stock dashboard back — the recovery for a white screen after
/// a restart with no OpenDash installed. Same wake → force-stop → HOME-intent
/// sequence; [viaHome] is true when the stock dash is the home app (it is
/// whenever OpenDash isn't the home screen).
Operation launchStockOps(Adb adb, {required bool viaHome}) =>
    Operation('Starting the stock dashboard', [
      (
        OpStep('launch', 'Start the stock dashboard'),
        _launch(
          adb,
          package: kStockPackage,
          activity: kStockActivity,
          viaHome: viaHome,
        ),
      ),
    ]);

/// Asks OpenDash whether the scooter may restart: parked, stopped and
/// unplugged, by the scooter's own data. A stopped OpenDash gets no broadcast
/// (it is not started for this), and one that does not answer within
/// [timeout] counts as unknown, never as a no: a stuck dashboard is when a
/// restart is wanted most.
Future<RestartCheck> askRestartCheck(
  Adb adb, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  try {
    final r = await adb
        .shell(
          'timeout 4 am broadcast -a $kRestartCheckAction -n $kOpenDashQueryReceiver',
        )
        .timeout(timeout);
    return parseRestartCheck(r.output);
  } catch (_) {
    return RestartCheck.unknown;
  }
}

/// Restarts the scooter's Android head unit, after asking OpenDash again at
/// the tap: the dialog may have been up while the scooter moved off or was
/// plugged in. A live "no" stops it. No answer goes on only when the rider
/// said it is parked ([riderVouched]), as on OpenDash's own Restart Scooter.
/// A lost ADB connection after the command is sent is expected while it
/// reboots, so report that as a warning with reconnect guidance rather than
/// as a failed reboot.
/// How long `reboot` may go unanswered. A head unit going down often drops
/// off Wi-Fi without closing the socket, and the shell would otherwise wait
/// out the link's 120 s socket timeout with the step still spinning.
const rebootAnswerWithin = Duration(seconds: 10);

Operation rebootScooterOps(
  Adb adb, {
  required bool riderVouched,
  Future<RestartCheck> Function()? check,
  Duration answerWithin = rebootAnswerWithin,
}) => Operation('Restarting the scooter', [
  (
    OpStep('check', 'Check the scooter is parked'),
    (step, changed) async {
      final c = await (check ?? () => askRestartCheck(adb))();
      if (c.blocked) throw StepError(restartRefusal(c));
      if (!c.cleared && !riderVouched) {
        throw const StepError(
          "Couldn't check the scooter is parked. Try again.",
        );
      }
    },
  ),
  (
    OpStep('reboot', 'Restart the scooter', endsConnection: true),
    (step, changed) async {
      try {
        final r = await adb.shell('reboot').timeout(answerWithin);
        if (r.exitCode != 0) {
          throw StepError(
            _firstLine(r.output).isEmpty
                ? 'The scooter refused to restart.'
                : _firstLine(r.output),
          );
        }
      } on TimeoutException {
        throw const StepWarning(
          'The scooter did not answer the restart command. Wait for it to finish starting, then reconnect. Wait for the scooter to finish starting, then reconnect.',
        );
      } on AdbFailure catch (e) {
        // Not connected at all: `reboot` never went out.
        if (!e.linkWasUp) rethrow;
        throw const StepWarning(
          'The connection closed while restarting. Wait for the scooter to finish starting, then reconnect.',
        );
      }
    },
  ),
]);

const kAlreadyRemoved = 'It was already removed.';

/// Removes the OpenDash Helper on the scooter when the APK at [apk] was not
/// signed by its key: a clone's, which blocks the install. True once it is
/// gone; false when it is OpenDash's own, a key is unread, or pm refused.
Future<bool> _foreignHelperRemoved(Adb adb, String apk) async {
  final want = fileSigners(apk);
  final have = await installedSigners(adb.shell, kHelperPackage);
  if (want == null || have == null || have.isEmpty || have.any(want.contains)) {
    return false;
  }
  final r = await adb.shell('pm uninstall $kHelperPackage');
  return r.output.contains('Success');
}

/// `pm uninstall` of [pkg] as a step, as every removal here does it.
StepAction pmUninstallStep(Adb adb, String pkg) => _pmUninstall(adb, pkg);

StepAction _pmUninstall(Adb adb, String pkg) => (step, changed) async {
  final r = await adb.shell('pm uninstall $pkg');
  if (!r.output.contains('Success')) {
    // pm says DELETE_FAILED_INTERNAL_ERROR for a package that isn't there:
    // a second tap on a list not yet refreshed. What was asked is done.
    final there = await adb.shell('pm path $pkg');
    if (!there.output.contains('package:')) {
      step.detail = kAlreadyRemoved;
      changed();
      return;
    }
    throw StepError(
      _firstLine(r.output).isEmpty ? 'Uninstall failed.' : _firstLine(r.output),
    );
  }
};

/// Restoring `cust` closes the scooter's ports, so a dropped link after the
/// call is expected: any error here counts as success.
StepAction _restoreMode(Adb adb, String host, String mode) =>
    (step, changed) async {
      try {
        await adb.setScooterMode(host, mode);
      } catch (_) {}
    };

/// What a stopped operation had done, step by step, for the progress screen.
String stoppedPartWay(List<OpStep> steps) {
  final done = [
    for (final s in steps)
      if (s.state == StepState.done || s.state == StepState.warning) s.label,
  ];
  final left = [
    for (final s in steps)
      if (s.state != StepState.done && s.state != StepState.warning) s.label,
  ];
  return [
    done.isEmpty ? 'Stopped before anything was done.' : 'Done before the stop: ${done.join('; ')}.',
    if (left.isNotEmpty) 'Not done: ${left.join('; ')}.',
  ].join(' ');
}

Operation uninstallOps(
  Adb adb, {
  String? host,
  String? priorMode,
  Duration stockStartWithin = const Duration(seconds: 10),
  DiagnosticsShell Function(String host) diagnostics = GrpcDiagnostics.new,
}) {
  late final Operation op;
  return op = Operation('Removing OpenDash', cleanup: () async {
    if (op.cancelled) op.cancelNote = stoppedPartWay(op.steps);
  }, [
      (
        OpStep('home', 'Give the home screen back to the stock dashboard'),
        _soft(
          adb,
          'cmd package set-home-activity $kStockActivity',
          "Couldn't set the stock dashboard as home. Pick it when the scooter asks which home app to use.",
        ),
      ),
      (
        OpStep('stock', 'Start the stock dashboard'),
        // Not -W: a stock dashboard slow to draw held this for a minute.
        _soft(
          adb,
          'am start -n $kStockActivity',
          "Couldn't start the stock dashboard; it starts on the next boot.",
          within: stockStartWithin,
        ),
      ),
      helperRemoveStep(adb),
      linkEngineRemoveStep(adb),
      // Android tells an app nothing of its uninstall, so its block on
      // Ola's updates is taken off here, through the root service it used.
      if (host != null) firmwareBlockStep(host, diagnostics),
      (
        OpStep('uninstall', 'Uninstall OpenDash'),
        _pmUninstall(adb, kOpenDashPackage),
      ),
      if (host != null && priorMode != null && priorMode != 'mfg')
        (
          OpStep('mode', "Restore the scooter's previous mode"),
          _restoreMode(adb, host, priorMode),
        ),
    ]);
}

Operation uninstallOtherOps(Adb adb, String pkg) {
  if (isStockPackage(pkg)) {
    throw ArgumentError.value(pkg, 'pkg', 'stock packages are never removed');
  }
  if (pkg == kHelperPackage) {
    throw ArgumentError.value(pkg, 'pkg', 'the helper goes with OpenDash');
  }
  if (pkg == kLinkEnginePackage) {
    throw ArgumentError.value(pkg, 'pkg', 'OpenDash Link goes with OpenDash');
  }
  final name = appLabel(pkg);
  return Operation('Removing $name', [
    (OpStep('uninstall', 'Uninstall $name'), _pmUninstall(adb, pkg)),
  ]);
}

class OtherApp {
  const OtherApp(
    this.package,
    this.versionName, {
    required this.isOpenDash,
    this.signer,
    this.isHelper = false,
    this.flag,
    this.label,
    this.checking = false,
    this.known,
  });
  final String package;

  /// What OpenDash offered under this name when it was found, while
  /// [checking]: a list fetched meanwhile must not drop the check.
  final KnownApp? known;

  /// Its signer hasn't been read yet ([checkApps]): [signer] is null and
  /// [flag] may still come. Unknown until then, never taken as genuine.
  final bool checking;

  /// This app once its signer's [certs] are read; null when they couldn't be.
  OtherApp checked(List<String>? certs) {
    final known = checking ? this.known : knownApps[package];
    return OtherApp(
      package,
      versionName,
      isOpenDash: isOpenDash,
      isHelper: isHelper,
      label: label,
      flag: isHelper ? null : flag ?? flaggedFor(CompanionCatalog.flagged, package, certs),
      signer: !isHelper && known != null && known.signer.isNotEmpty
          ? checkSigner(known, certs)
          : (isHelper || fromOpenDashDeveloper) && certs != null
          ? openDashKeyIn(certs)
          : null,
    );
  }

  /// The name the app gives itself, read only for an OpenDash signed by
  /// another key: a clone under OpenDash's package that the rider should see
  /// named for what it is.
  final String? label;
  final String? versionName;
  final bool isOpenDash;

  /// OpenDash Helper: part of OpenDash, never removed on its own.
  final bool isHelper;

  /// The catalogue's warning about this app (`flagged`: its name and
  /// reason), when it matches one.
  final Map<String, Object?>? flag;

  /// Named under OpenDash's developer's domain ([byOpenDashDeveloper]):
  /// [signer] then says whether OpenDash's release key signed it, since
  /// any APK can take a package name.
  bool get fromOpenDashDeveloper => byOpenDashDeveloper(package);

  /// For an app OpenDash offers: whether its developer signed it. Null for
  /// any other app, which there is no key to check against.
  final SignerCheck? signer;

  /// What OpenDash says of it, for the list and its order.
  AppStanding get standing => isOpenDash || isHelper
      ? AppStanding.openDash
      : flag != null
      ? AppStanding.warned
      : knownApps.containsKey(package)
      ? AppStanding.listed
      : fromOpenDashDeveloper && signer == SignerCheck.genuine
      ? AppStanding.openDash
      : AppStanding.unchecked;
}

/// Where an app on the scooter stands, in the order the list shows them.
enum AppStanding {
  /// On OpenDash's list of apps it warns about (`flagged`).
  warned,

  /// OpenDash itself, its helper, or another app its release key signed.
  openDash,

  /// One OpenDash offers on its Apps screen.
  listed,

  /// Anything else: OpenDash knows nothing of it.
  unchecked,
}

/// Removes every app in [warned] (packages OpenDash warns about), then, if
/// OpenDash Helper is installed, adds it back to Android's accessibility
/// list after whatever else is on it: S1 Mods replaces that list and so
/// switches the helper off. The scooter's service mode is left as it is:
/// setting it back closes the network adb this app reaches the scooter by.
Operation cleanUpWarnedOps(
  Adb adb,
  List<String> warned, {
  required bool helper,
}) {
  for (final pkg in warned) {
    if (isStockPackage(pkg) ||
        pkg == kHelperPackage ||
        pkg == kOpenDashPackage) {
      throw ArgumentError.value(pkg, 'warned', 'never removed here');
    }
  }
  return Operation('Cleaning up', [
    for (final pkg in warned)
      (OpStep('uninstall-$pkg', 'Uninstall $pkg'), _pmUninstall(adb, pkg)),
    if (helper)
      (
        OpStep('helper-on', 'Switch OpenDash Helper back on'),
        _helperBackOn(adb),
      ),
  ]);
}

StepAction _helperBackOn(Adb adb) => (step, changed) async {
  try {
    final current = await adb.shell(
      'settings get secure enabled_accessibility_services',
    );
    if (current.exitCode != 0) throw const StepWarning(kHelperNotOn);
    final next = withHelperService(current.output);
    if (next == null) {
      step.detail = 'It was on already.';
      changed();
      return;
    }
    await adb.shell(
      "settings put secure enabled_accessibility_services '$next'",
    );
    await adb.shell('settings put secure accessibility_enabled 1');
    final after = await adb.shell(
      'settings get secure enabled_accessibility_services',
    );
    if (withHelperService(after.output) != null) {
      throw const StepWarning(kHelperNotOn);
    }
  } on StepWarning {
    rethrow;
  } catch (e) {
    step.cause = e is AdbFailure ? e.cause : '$e';
    throw const StepWarning(kHelperNotOn);
  }
};

class ScooterStatus {
  const ScooterStatus({
    required this.isOlaHeadUnit,
    this.openDashVersion,
    this.openDashBuild,
    this.openDashIsHome = false,
    this.density,
    this.otherApps = const [],
    this.accepts,
    this.stagedBuild,
    this.noticesHandled,
    this.read,
  });

  /// This status with its [otherApps] checked.
  ScooterStatus withApps(List<OtherApp> apps) => ScooterStatus(
    isOlaHeadUnit: isOlaHeadUnit,
    openDashVersion: openDashVersion,
    openDashBuild: openDashBuild,
    openDashIsHome: openDashIsHome,
    density: density,
    otherApps: apps,
    accepts: accepts,
    stagedBuild: stagedBuild,
    noticesHandled: noticesHandled,
    read: read,
  );

  /// The read it came from: the same before and after its apps are checked.
  final Object? read;

  /// Every app's signer has been read, or couldn't be. Until then
  /// [flaggedIds] may be short of one.
  bool get appsChecked => !otherApps.any((a) => a.checking);

  final bool isOlaHeadUnit;
  final String? openDashVersion;
  final int? openDashBuild;
  final bool openDashIsHome;
  final int? density;
  final List<OtherApp> otherApps;

  /// Whether the OpenDash installed carries OpenDash's release key: null
  /// when none is installed or its certificate couldn't be read.
  SignerCheck? get openDashSigner =>
      otherApps.where((a) => a.isOpenDash).firstOrNull?.signer;

  /// The name of the app under OpenDash's package that OpenDash didn't sign,
  /// when it calls itself something else ("RITDASH HMI"); null otherwise.
  String? get foreignOpenDashName {
    final od = otherApps.where((a) => a.isOpenDash).firstOrNull;
    if (od?.signer != SignerCheck.mismatch) return null;
    final name = od?.label;
    return name == null || name.toLowerCase() == 'opendash' ? null : name;
  }

  /// OpenDash's answer for this app; null when it hasn't published one.
  final OpenDashAccepts? accepts;

  /// The build already sent and waiting on the dashboard.
  final int? stagedBuild;

  /// The catalogue notices the dashboard says the rider handled there
  /// (`notices-handled.json`); null from an OpenDash that writes none.
  final Set<String>? noticesHandled;

  /// The `flagged` ids of the apps on the scooter.
  Set<String> get flaggedIds => {
    for (final a in otherApps)
      if (a.flag?['id'] case final String id) id,
  };

  bool get openDashInstalled => openDashBuild != null;

  /// [openDashBuild] when it can be believed: not that of a copy signed by
  /// another key, which can claim any build and so hide every update.
  int? get trustedBuild =>
      openDashSigner == SignerCheck.mismatch ? null : openDashBuild;
}

/// The scooter answers adb but Android on it doesn't yet: it has just
/// restarted. Nothing can be said about what is installed.
class ScooterNotReady implements Exception {
  const ScooterNotReady();
}

/// Which kind of status command it was, for the log: its first words, never
/// a package or a path. Two riders' logs showed a status read dying on
/// "a status line got no answer" over and over (2026-12-10, -13) with no
/// way to tell which line the scooter did not answer.
String statusLineKind(String cmd) => cmd
    .split(RegExp(r'\s+'))
    .takeWhile((w) => !w.contains('.') && !w.contains('/') && !w.startsWith('-') && !w.startsWith("'"))
    .take(3)
    .join(' ');

/// How long each kind of status line took, for the app's log.
class LineTimes {
  final _kinds = <String, ({int lines, Duration took})>{};

  void add(String kind, Duration took) {
    final had = _kinds[kind];
    _kinds[kind] = (lines: (had?.lines ?? 0) + 1, took: (had?.took ?? Duration.zero) + took);
  }

  @override
  String toString() => [
    for (final e in _kinds.entries) '${e.key} ${seconds(e.value.took)}${e.value.lines > 1 ? ' (${e.value.lines})' : ''}',
  ].join(', ');
}

String seconds(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';

/// Whether [certs] hold OpenDash's release key.
SignerCheck openDashKeyIn(List<String> certs) =>
    certs.contains(openDashCertDigest) ? SignerCheck.genuine : SignerCheck.mismatch;

/// A status, with the apps whose signers are still to be read.
class StatusRead {
  const StatusRead(this.status, {this.facts = const {}, this.sdk});
  final ScooterStatus status;
  final Map<String, PackageFacts> facts;
  final int? sdk;

  /// How many are left to read.
  int get pending => status.otherApps.where((a) => a.checking).length;
}

/// Whether the scooter still answers a line, asked for at most 5 s.
Future<bool> answers(Adb adb, [Duration within = const Duration(seconds: 5)]) async {
  const most = Duration(seconds: 5);
  try {
    await adb.shell('echo ok').timeout(within < most ? within : most);
    return true;
  } catch (_) {
    return false;
  }
}

typedef _Sh = Future<ShellReply> Function(String cmd);

/// [timeout] is for each line. A status line answers in a second or two, and
/// the link's own timeout is minutes long (an install needs that): a line
/// that takes longer is on a dead link, which is dropped at once, unless
/// nobody is waiting for it any more ([stopped]).
///
/// [behind]: it runs behind the screen, where another transfer can have the
/// link busy. A line that is late is then left unanswered, and the link kept,
/// as long as the scooter still answers at all.
_Sh _statusShell(Adb adb, Duration timeout, LineTimes? times, [bool Function()? stopped, bool behind = false]) => (cmd) async {
  // The link may be another connect's by now.
  if (stopped?.call() ?? false) throw const AdbFailure('Stopped.');
  final clock = Stopwatch()..start();
  try {
    return await adb
        .shell(cmd)
        .timeout(
          timeout,
          onTimeout: () async {
            if (behind && !(stopped?.call() ?? false) && await answers(adb, timeout)) {
              return ShellReply(output: '', exitCode: 1);
            }
            if (!(stopped?.call() ?? false)) await adb.disconnect();
            throw AdbFailure(
              'Lost the connection to the scooter.',
              cause: 'a status line got no answer (${statusLineKind(cmd)})',
            );
          },
        );
  } finally {
    times?.add(statusLineKind(cmd), clock.elapsed);
  }
};

/// The signer of [pkg]: remembered for this very APK, else read and
/// remembered.
Future<List<String>?> _signersOf(_Sh sh, String pkg, PackageFacts? facts, int? sdk, Prefs? prefs) async {
  final key = facts?.signerKey(sdk);
  final had = key == null ? null : prefs?.signersOf(key);
  if (had != null) return had;
  final certs = await installedSigners(sh, pkg, sdk: sdk, apk: facts?.path);
  if (key != null && certs != null) await prefs?.rememberSigners(key, certs);
  return certs;
}

/// Everything about the scooter: [readScooter], then [checkApps].
Future<ScooterStatus> readStatus(
  Adb adb, {
  Prefs? prefs,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final read = await readScooter(adb, prefs: prefs, timeout: timeout);
  return (await checkApps(adb, read, prefs: prefs, timeout: timeout))!;
}

/// What connecting waits for: OpenDash (its signer too, which every
/// decision about it goes by), the apps and their versions. An app whose
/// signer is not remembered is [OtherApp.checking]; [checkApps] reads those.
/// [onApps] counts the apps read. [prefs] keeps the app list's entries of
/// the apps found ([CompanionCatalog.remember]) and the signers read.
Future<StatusRead> readScooter(
  Adb adb, {
  Prefs? prefs,
  Duration timeout = const Duration(seconds: 20),
  void Function(int done, int total)? onApps,
  LineTimes? times,
  bool Function()? stopped,
}) async {
  final sh = _statusShell(adb, timeout, times, stopped);
  final stock = await sh('pm path $kStockPackage');
  if (!stock.output.contains('package:')) {
    // No stock dashboard is only a finding when the package manager is
    // answering: after a restart it isn't yet, and every package is missing.
    final any = await sh('pm path android');
    if (!any.output.contains('package:')) throw const ScooterNotReady();
    return const StatusRead(ScooterStatus(isOlaHeadUnit: false));
  }
  final od = parseDumpsysVersion(
    (await sh('dumpsys package $kOpenDashPackage')).output,
  );
  final home = parseHomeActivity(
    (await sh(
      'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME',
    )).output,
  );
  final density = parseDensity((await sh('wm density')).output);
  final listed = (await sh('pm list packages -3')).output;
  final pkgs = parseThirdPartyPackages(listed);
  final sdk = await androidSdk(sh);
  // Left out of the apps below, which are what can be removed; shown so the
  // rider knows what it is.
  final helper = listed.split('\n').any((l) => l.trim() == 'package:$kHelperPackage');
  final all = [if (helper) kHelperPackage, ...pkgs];

  final facts = <String, PackageFacts>{};
  onApps?.call(0, all.length);
  for (var i = 0; i < all.length; i += kPackageBatch) {
    final batch = all.skip(i).take(kPackageBatch).toList();
    final askable = batch.where(validPackageName).toList();
    if (askable.isNotEmpty) {
      final mark = newBatchMark();
      facts.addAll(parsePackageBatch((await sh(packageBatchCommand(askable, mark))).output, mark));
    }
    for (final pkg in batch) {
      if (facts.containsKey(pkg) || pkg == kOpenDashPackage) continue;
      facts[pkg] = PackageFacts(versionName: parseDumpsysVersion((await sh('dumpsys package $pkg')).output).versionName);
    }
    onApps?.call(i + batch.length, all.length);
  }

  final others = <OtherApp>[];
  for (final pkg in all) {
    if (pkg == kOpenDashPackage) {
      // Anyone can build an APK under OpenDash's name: the key says whose it is.
      final certs = await _signersOf(sh, pkg, facts[pkg], sdk, prefs);
      final signer = certs == null ? null : openDashKeyIn(certs);
      others.add(
        OtherApp(
          pkg,
          od.versionName,
          isOpenDash: true,
          signer: signer,
          label: signer == SignerCheck.mismatch
              ? parseAppLabel(
                  (await sh(
                    'cmd package query-activities -a android.intent.action.MAIN -c android.intent.category.HOME -p $pkg',
                  )).output,
                )
              : null,
        ),
      );
      continue;
    }
    final isHelper = pkg == kHelperPackage;
    final flagged = CompanionCatalog.flagged;
    // A package name matches without reading the APK; a certificate, for any
    // app, needs it read.
    final flag = isHelper ? null : flaggedFor(flagged, pkg, null);
    final app = OtherApp(pkg, facts[pkg]?.versionName, isOpenDash: false, isHelper: isHelper, flag: flag, checking: true, known: knownApps[pkg]);
    final wanted =
        isHelper ||
        byOpenDashDeveloper(pkg) ||
        (app.known?.signer.isNotEmpty ?? false) ||
        (flag == null && flagged.any((f) => f['signers'] is List));
    final key = facts[pkg]?.signerKey(sdk);
    final had = key == null ? null : prefs?.signersOf(key);
    others.add(!wanted ? app.checked(null) : had != null ? app.checked(had) : app);
  }
  if (prefs != null) await CompanionCatalog.remember(prefs, pkgs);
  OpenDashAccepts? accepts;
  int? staged;
  Set<String>? notices;
  if (od.versionCode != null) {
    accepts = parseAccepts(
      (await sh('cat $kOpenDashInbox/accepts.json')).output,
    );
    final beta = accepts?.beta;
    if (prefs != null && beta != null) await prefs.setLastScooterBeta(beta);
    staged = parseStagedBuild(
      (await sh('cat $kOpenDashInbox/incoming/opendash-release.json')).output,
    );
    if (od.versionCode! >= kOpenDashNoticesBuild) {
      notices = parseHandledNotices(
        (await sh('cat $kOpenDashInbox/$kOpenDashNoticesFile')).output,
      );
    }
  }
  return StatusRead(
    ScooterStatus(
      isOlaHeadUnit: true,
      accepts: accepts,
      stagedBuild: staged,
      noticesHandled: notices,
      openDashVersion: od.versionName,
      openDashBuild: od.versionCode,
      openDashIsHome: home == kOpenDashActivity,
      density: density.override ?? density.physical,
      otherApps: others,
      read: Object(),
    ),
    facts: facts,
    sdk: sdk,
  );
}

/// [read]'s status with every signer read that was still to be. Null when
/// [stopped] says nobody wants it any more: nothing is decided on half of it.
Future<ScooterStatus?> checkApps(
  Adb adb,
  StatusRead read, {
  Prefs? prefs,
  Duration timeout = const Duration(seconds: 20),
  void Function(int done, int total)? onApps,
  LineTimes? times,
  bool Function()? stopped,
}) async {
  final sh = _statusShell(adb, timeout, times, stopped, true);
  final total = read.pending;
  var done = 0;
  if (total > 0) onApps?.call(0, total);
  final apps = <OtherApp>[];
  for (final app in read.status.otherApps) {
    if (!app.checking) {
      apps.add(app);
      continue;
    }
    if (stopped?.call() ?? false) return null;
    apps.add(app.checked(await _signersOf(sh, app.package, read.facts[app.package], read.sdk, prefs)));
    if (stopped?.call() ?? false) return null;
    onApps?.call(++done, total);
  }
  return read.status.withApps(apps);
}
