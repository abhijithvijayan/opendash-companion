import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide StepState;

import '../adb/adb_api.g.dart';
import '../flows.dart';
import '../link/link_config.dart';
import '../link/link_service.dart';
import '../releases/release.dart';
import '../releases/verify.dart';
import '../scooter/apk_signer.dart';
import '../scooter/catalog.dart';
import '../scooter/channel_handoff.dart';
import '../scooter/ids.dart';
import '../scooter/inbox_handoff.dart';
import '../scooter/link_engine.dart';
import '../scooter/link_handoff.dart';
import '../scooter/known_apps.dart';
import '../scooter/memory.dart';
import '../scooter/operations.dart';
import '../scooter/parse.dart';
import '../scooter/terms_handoff.dart';
import '../scooter/theme_handoff.dart';
import '../state/prefs.dart';
import '../state/projection.dart';
import '../state/auto_send.dart';
import '../state/providers.dart';
import '../state/theme_store.dart';
import '../store/pack_handoff.dart';
import '../store/store_book.dart';
import 'progress_screen.dart';
import 'report_actions.dart' show openUrl;
import 'restart_dialog.dart';
import 'theme_picker.dart';
import 'theme_send.dart' show sendOverLiveLink;
import 'widgets.dart';

final hostApiProvider = Provider<AdbHostApi>((ref) => AdbHostApi());

const _uninstallNote =
    'OpenDash turned off the stock dashboard\'s update auto-download. Use OpenDash\'s '
    '"Restore stock update settings" first, or turn it on later in the stock dashboard.';

/// The scooter as an install sees it. A replace removes the OpenDash there
/// with its settings and inbox, so the install is a first one.
ScooterStatus? _statusFor(WidgetRef ref, bool replace) {
  final status = ref.read(connectionProvider).status;
  return status == null || !replace
      ? status
      : ScooterStatus(isOlaHeadUnit: status.isOlaHeadUnit);
}

/// The theme picked on the scooter screen that an install hands OpenDash;
/// null when there is nothing to hand it. Judged by the channel shown here:
/// the install hands that over too ([_channelStep]), ahead of the theme.
/// [build]: the OpenDash being installed; one that can't read a theme gets
/// none. What is on offer goes by the newer of it and the one installed.
String? _themeSent(WidgetRef ref, int? build, {bool replace = false}) {
  final status = _statusFor(ref, replace);
  if (status == null || !takesHandoffs(build)) return null;
  return themeToSend(
    status,
    ref.read(themePickProvider),
    beta: ref.read(betaChannelProvider),
    build: max(build!, status.openDashBuild ?? 0),
  );
}

/// [_themeSent] as an install step.
({HandoffStep? theme, HandoffStep? themePack}) _themeSteps(
  WidgetRef ref,
  int? build, {
  bool replace = false,
}) {
  final status = _statusFor(ref, replace);
  final theme = _themeSent(ref, build, replace: replace);
  if (status == null || theme == null) return (theme: null, themePack: null);
  if (theme != 'classic' && build != null && build >= kOpenDashPackBuild) {
    return (theme: null, themePack: _galleryThemePackStep(ref, theme, build));
  }
  return (
    theme: themeHandoffStep(
      ref.read(adbProvider),
      theme,
      inboxThere: status.accepts != null,
    ),
    themePack: null,
  );
}

HandoffStep _galleryThemePackStep(WidgetRef ref, String id, int build) => (
  beforeLaunch: false,
  step: (
    OpStep('theme-pack', 'Send ${themeName(id)}'),
    (step, changed) async {
      final connection = ref.read(connectionProvider.notifier);
      try {
        final adb = ref.read(adbProvider);
        final result = await ref
            .read(sourcesProvider.notifier)
            .prepareGalleryTheme(
              id,
              scooterBuild: build,
              beta: ref.read(betaChannelProvider),
            );
        final theme = result.theme;
        if (theme == null) {
          throw StepWarning(
            result.error ?? 'The selected theme could not be prepared.',
          );
        }
        final request = await sendOverLiveLink(
          connection,
          step,
          () async {
            var there = false;
            for (var i = 0; i < kInboxTries && !there; i++) {
              if (step.cancelled) throw const StepError('Stopped.');
              there =
                  (await adb.shell('[ -f $kOpenDashInbox/accepts.json ]'))
                      .exitCode ==
                  0;
              if (!there) await Future<void>.delayed(kInboxPoll);
            }
            if (!there) {
              throw const StepWarning(
                'OpenDash started, but did not make its theme inbox. The selected theme was not sent.',
              );
            }
            return packHandoff(
              adb,
              [theme.file],
              tryIt: theme.file.sha,
              galleryIndex: theme.index,
            );
          },
          failure:
              'OpenDash was installed, but the selected theme could not be sent. Open Themes and try again.',
          warn: true,
        );
        OpenDashAccepts? accepts;
        try {
          accepts = parseAccepts(
            (await adb.shell('cat $kOpenDashInbox/accepts.json')).output,
          );
        } catch (_) {
          // If the new build has not published its capability yet, preserve the send behavior.
        }
        if (accepts?.themeReceipts == 1) {
          final receipt = await waitForThemeHandoffReceipt(
            adb,
            request,
            cancelled: () => step.cancelled,
          );
          if (receipt == null) {
            throw const StepWarning(
              'OpenDash has not confirmed the theme. If the scooter is moving or locked, stop and unlock it; check the scooter screen before sending again.',
            );
          }
          final issue = packReceiptProblem(
            receipt,
            names: {theme.file.sha: theme.name},
            tryIt: theme.file.sha,
          );
          if (issue != null) throw StepWarning(issue);
          step.detail =
              'OpenDash accepted ${theme.name} and started its 30-second trial. Tap Keep on the scooter to keep it.';
          changed();
        }
        final scooter = ref.read(scooterKeyProvider);
        if (scooter != null) {
          await ref.read(storeBookProvider).recordSent(scooter, [
            SentPack(
              space: theme.file.space,
              id: theme.id,
              version: theme.version,
              sha256: theme.file.sha,
              name: theme.name,
            ),
          ]);
        }
      } on StepError {
        rethrow;
      } on StepWarning {
        rethrow;
      } catch (e) {
        step.cause ??= '${e.runtimeType}';
        throw const StepWarning(
          'OpenDash was installed, but the selected theme could not be sent. Open Themes and try again.',
        );
      }
    },
  ),
);

/// The update channel shown on the scooter screen, as an install step; null
/// when OpenDash is already on it or [build], the OpenDash being installed,
/// can't read it.
HandoffStep? _channelStep(WidgetRef ref, int? build, {bool replace = false}) {
  final status = _statusFor(ref, replace);
  final beta = status == null || !takesHandoffs(build)
      ? null
      : channelToSend(status, ref.read(betaPickProvider));
  if (status == null || beta == null) return null;
  return channelHandoffStep(
    ref.read(adbProvider),
    beta,
    inboxThere: status.accepts != null,
  );
}

/// The rider's acceptance of the terms, for an OpenDash [build] that takes
/// handoffs. Sent with every install: a newer text accepted here is passed
/// on with the next one.
HandoffStep? _termsStep(WidgetRef ref, int? build, {bool replace = false}) {
  final status = _statusFor(ref, replace);
  if (status == null || !takesHandoffs(build)) return null;
  return termsHandoffStep(
    ref.read(adbProvider),
    inboxThere: status.accepts != null,
  );
}

/// The over-the-air update link handed over with an install, so the scooter can
/// keep OpenDash up to date on its own data later. [config] is resolved before
/// the install starts (over the phone's own data); a disabled toggle hands over
/// only that, telling OpenDash to keep the link down.
HandoffStep? _linkStep(WidgetRef ref, LinkConfig? config, int? build, {bool replace = false}) {
  final status = _statusFor(ref, replace);
  if (status == null) return null;
  // An OpenDash from before the link reads no such file: none is left there.
  if (build == null || build < kLinkFirstOpenDashBuild) return null;
  final enabled = ref.read(prefsProvider).linkForUpdates;
  return linkHandoffStep(
    ref.read(adbProvider),
    enabled: enabled,
    config: enabled ? config : null,
    inboxThere: status.accepts != null,
  );
}

/// OpenDash Link, the engine of the over-the-air update link, installed or
/// updated with OpenDash and given its VPN consent (`linkEngineStep`). Only
/// for a rider who has "Over-the-air updates" on: with it off nothing of it is
/// downloaded or installed.
(OpStep, StepAction)? _linkEngineStep(WidgetRef ref, int? build) {
  final prefs = ref.read(prefsProvider);
  final part = linkPart(CompanionCatalog.current.parts);
  if (!linkGoesWith(linkOn: prefs.linkForUpdates, openDashBuild: build, part: part)) return null;
  final client = ref.read(httpProvider);
  return linkEngineStep(
    ref.read(adbProvider),
    latest: () => checkRelease(
      prefs,
      client,
      repo: part.releasesRepo,
      jsonAsset: part.releaseFile,
      log: (line) => ref.read(appLogProvider).add('OpenDash Link $line'),
    ),
    fetch: (release, dir, onProgress) => download(client, release, dir, onProgress),
    inspect: ref.read(inspectProvider),
  );
}

/// Fetches the current link config to provision onto the scooter. Null when the
/// rider turned the link off or the build carries no control-plane URL/key;
/// never throws (a control-plane problem just means no config this time).
Future<LinkConfig?> _resolveLinkConfig(WidgetRef ref) async {
  final prefs = ref.read(prefsProvider);
  if (!prefs.linkForUpdates || kLinkBase.isEmpty || kLinkKey.isEmpty) return null;
  final svc = LinkService(
    prefs: prefs,
    client: ref.read(httpProvider),
    base: Uri.tryParse(kLinkBase),
    key: kLinkKey,
    deviceId: await prefs.linkDeviceId(),
  );
  try {
    return await svc.configForHandoff();
  } catch (_) {
    return null;
  }
}

/// Whether a progress screen is up. One started from it (the companion's
/// update offered once OpenDash's is done) runs in it, not in a second one.
bool _progressShown = false;

/// A picked APK kept past its install for the failure screen's Replace.
bool _keepPicked = false;

Future<void> _run(BuildContext context, WidgetRef ref, Operation op) {
  final done = ref.read(operationProvider.notifier).start(op);
  // Looked up while OpenDash installs, for the step that may follow it.
  if (installsOpenDash(op.remindsOfUpdates, op.steps)) unawaited(ref.read(projectionReleasesProvider.notifier).prepare());
  if (_progressShown) return done;
  _progressShown = true;
  Navigator.of(context)
      .push<bool>(MaterialPageRoute(builder: (_) => const ProgressScreen()))
      .then((choose) async {
        _progressShown = false;
        if (_keepPicked) {
          _keepPicked = false;
          await _clearPicked();
        }
        if (choose == true && context.mounted) return _pickApk(context, ref);
      });
  return done;
}

/// Runs [op] on the progress screen, as every action here does.
Future<void> runOperation(BuildContext context, WidgetRef ref, Operation op) =>
    _run(context, ref, op);

/// Asks before an install removes the OpenDash on the scooter, which is
/// signed by another key. In place of the install's own question, so the
/// rider is asked once.
Future<bool> confirmReplace(BuildContext context, ReplaceKind kind, {String? name}) => confirm(
  context,
  title: kReplaceTitle,
  body: '${replaceBody(kind, name: name)}\n\n$kParkedWarning',
  confirm: 'Replace',
  danger: true,
);

const kReplaceTitle = 'Replace the OpenDash on the scooter?';

/// [name]: what the app there calls itself, when it isn't OpenDash
/// ([ScooterStatus.foreignOpenDashName]).
String replaceBody(ReplaceKind kind, {String? name}) => switch (kind) {
  ReplaceKind.official when name != null =>
    '"$name" is on the scooter in OpenDash\'s place: it uses OpenDash\'s name on Android but isn\'t signed with '
        "OpenDash's release key, so it isn't an OpenDash release. "
        'It will be removed first, with its settings, and the official OpenDash installed.',
  ReplaceKind.official =>
    "The OpenDash on the scooter isn't signed with OpenDash's release key, so it can't be updated. "
        'It will be removed first, with its settings, and the official OpenDash installed.',
  ReplaceKind.yoursOverOfficial => 'This removes the official OpenDash first, with its settings, and installs your build.',
  ReplaceKind.yours when name != null =>
    'This removes "$name" from the scooter first, with its settings, and installs your build.',
  ReplaceKind.yours => 'This removes the OpenDash on the scooter first, with its settings, and installs your build.',
};

String? _foreignName(WidgetRef ref) => ref.read(connectionProvider).status?.foreignOpenDashName;

void _logReplace(WidgetRef ref, String outcome) =>
    ref.read(appLogProvider).add('replace OpenDash: $outcome');

/// The failure screen's Replace: the install that Android refused for its
/// key, again with the OpenDash there removed first, after the same
/// question. It runs on the screen already up.
Future<void> replaceAfterFailure(BuildContext context, WidgetRef ref) async {
  final retry = ref.read(operationProvider)?.replace;
  if (retry == null) return;
  final ok = await confirmReplace(context, retry.kind, name: _foreignName(ref));
  if (!context.mounted) return;
  if (!ok) {
    _logReplace(ref, 'declined');
    return;
  }
  _run(context, ref, retry.op());
}

Future<void> installFromGitHub(
  BuildContext context,
  WidgetRef ref,
  Release r, {
  required bool update,
}) async {
  final status = ref.read(connectionProvider).status;
  final decision = replaceDecisionForRelease(
    present: status?.openDashInstalled ?? false,
    signer: status?.openDashSigner,
  );
  final replace = decision == ReplaceDecision.ask;
  final bool ok;
  if (replace) {
    ok = await confirmReplace(context, ReplaceKind.official, name: _foreignName(ref));
    if (!ok && context.mounted) _logReplace(ref, 'declined');
  } else {
    ok = await confirm(
      context,
      title: update
          ? 'Update to OpenDash ${r.version}?'
          : 'Install OpenDash ${r.version}?',
      body: '$kInstallHow\n\n$kParkedWarning${update ? ' Your settings and theme stay.' : ''}',
      confirm: update ? 'Update' : 'Install',
    );
  }
  if (!ok || !context.mounted) return;
  final linkCfg = await _resolveLinkConfig(ref);
  if (!context.mounted) return;
  Operation op({required bool replace}) {
    final themeSteps = _themeSteps(ref, r.build, replace: replace);
    return githubInstallOps(
      ref.read(adbProvider),
      ref.read(httpProvider),
      r,
      ref.read(downloadDirProvider),
      inspect: ref.read(inspectProvider),
      makeHome: ref.read(prefsProvider).makeHome,
      theme: themeSteps.theme,
      themePack: themeSteps.themePack,
      themeSent: _themeSent(ref, r.build, replace: replace),
      channel: _channelStep(ref, r.build, replace: replace),
      terms: _termsStep(ref, r.build, replace: replace),
      link: _linkStep(ref, linkCfg, r.build, replace: replace),
      linkEngine: _linkEngineStep(ref, r.build),
      comeBack: ref.read(connectionProvider.notifier).comeBack,
      replace: replace,
      replaceRetry: replace
          ? null
          : (op: () => op(replace: true), kind: ReplaceKind.official),
      host: ref.read(connectionProvider).host,
      diagnostics: ref.read(diagnosticsProvider),
    );
  }

  _run(context, ref, op(replace: replace));
}

/// Install now, from the update card: whatever the app was about to send by
/// itself, or is sending, gives way. A send under way is stopped and waited
/// out first; the install downloads the release again.
Future<void> installNow(BuildContext context, WidgetRef ref, Release r) async {
  ref.read(autoSendProvider.notifier).hold();
  final ops = ref.read(operationProvider.notifier);
  if (ref.read(operationProvider)?.background ?? false) {
    await ops.cancel();
    for (var i = 0; i < 100 && ops.running; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
  if (ops.running || !context.mounted) return;
  await installFromGitHub(context, ref, r, update: true);
}

/// Send to scooter, from the update card: now, instead of after the
/// countdown.
void sendNowFromCard(BuildContext context, WidgetRef ref, Release r) {
  final auto = ref.read(autoSendProvider.notifier);
  if (ref.read(autoSendProvider)?.release.build == r.build) {
    auto.sendNow();
  } else {
    auto.hold();
    sendToScooter(context, ref, r);
  }
}

/// Leaves the update on the scooter for OpenDash to offer. Nothing restarts,
/// so no "parked" question.
void sendToScooter(BuildContext context, WidgetRef ref, Release r) => _run(
  context,
  ref,
  sendToScooterOps(
    ref.read(adbProvider),
    ref.read(httpProvider),
    r,
    ref.read(downloadDirProvider),
    inspect: ref.read(inspectProvider),
    manual: true,
  ),
);

Future<void> installFromFile(
  BuildContext context,
  WidgetRef ref, {
  Release? release,
}) async {
  final url = releasePage(
    kOpenDashRepo,
    release: release,
    beta: ref.read(betaChannelProvider),
  );
  final choose = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Install from a file'),
      content: const SingleChildScrollView(child: Text(openDashFileHint)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Cancel'),
        ),
        TextButton.icon(
          onPressed: () => openUrl(c, ref, url),
          icon: const Icon(Icons.open_in_new_rounded),
          label: Text(byHandLabel(url)),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(c, true),
          icon: const Icon(Icons.folder_open_rounded),
          label: const Text('Choose APK'),
        ),
      ],
    ),
  );
  if (choose == true && context.mounted) await _pickApk(context, ref);
}

/// The picker hands over a copy of the rider's file in this app's cache: that
/// copy is removed when this ends, however it ends. The rider's own file is
/// never touched.
Future<void> _pickApk(BuildContext context, WidgetRef ref) async {
  if (!ref.read(actionsEnabledProvider)) return;
  final picked = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['apk'],
  );
  final path = picked?.files.single.path;
  if (path == null || !context.mounted || !ref.read(actionsEnabledProvider)) {
    await _clearPicked();
    return;
  }
  var handedOver = false;
  try {
    handedOver = await _installPicked(context, ref, path);
  } finally {
    if (!handedOver) await _clearPicked();
  }
}

Future<void> _clearPicked() async {
  try {
    await FilePicker.platform.clearTemporaryFiles();
  } catch (_) {
    // Best effort: a cache the system clears anyway.
  }
}

/// True once the install has started; it then clears the copy itself.
Future<bool> _installPicked(
  BuildContext context,
  WidgetRef ref,
  String path,
) async {
  final info = await ref.read(inspectProvider)(path);
  final verdict = verifyApk(
    fileSha256: await sha256OfFile(path),
    info: info,
    pinnedCert: kOpenDashCertSha256,
    expectedPackage: kOpenDashPackage,
  );
  if (!context.mounted) return false;
  final official = verdict is Official;
  switch (verdict) {
    case Rejected(:final why):
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text("Can't install this file"),
          content: Text(why),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return false;
    case Unofficial():
      final go = await confirm(
        context,
        title: 'Not an official build',
        body: "This APK is not signed with OpenDash's release key. Install it only if you built it yourself.",
        confirm: 'Install anyway',
        danger: true,
      );
      if (!go || !context.mounted) return false;
    case Official():
      break;
  }
  if (!context.mounted) return false;
  final status = ref.read(connectionProvider).status;
  final apkKeys = fileSigners(path);
  List<String>? installedKeys;
  if (status?.openDashInstalled ?? false) {
    try {
      installedKeys = await installedSigners(
        ref.read(adbProvider).shell,
        kOpenDashPackage,
      );
    } catch (_) {}
  }
  if (!context.mounted) return false;
  final decision = replaceDecision(
    present: status?.openDashInstalled ?? false,
    apk: apkKeys,
    installed: installedKeys,
  );
  final replace = decision == ReplaceDecision.ask;
  final kind = official
      ? ReplaceKind.official
      : installedKeys != null && installedKeys.contains(openDashCertDigest)
      ? ReplaceKind.yoursOverOfficial
      : ReplaceKind.yours;
  final bool ok;
  if (replace) {
    ok = await confirmReplace(context, kind, name: _foreignName(ref));
    if (!ok && context.mounted) _logReplace(ref, 'declined');
  } else {
    ok = await confirm(
      context,
      title: 'Install this OpenDash build?',
      body: kParkedWarning,
      confirm: 'Install',
    );
  }
  if (!ok || !context.mounted) return false;
  final linkCfg = await _resolveLinkConfig(ref);
  if (!context.mounted) return false;
  Operation op({required bool replace}) {
    final usage = companionUsageSteps(
      ref.read(adbProvider),
      ref.read(httpProvider),
      build: info?.versionCode,
      theme: _themeSent(ref, info?.versionCode, replace: replace),
    );
    final themeSteps = _themeSteps(ref, info?.versionCode, replace: replace);
    // The rider's copy stays while Replace is on offer, until the screen
    // closes ([_run]) or the replace that uses it ends.
    late final Operation built;
    built = installOps(
      ref.read(adbProvider),
      path,
      makeHome: ref.read(prefsProvider).makeHome,
      cleanup: () async {
        await usage?.abandon();
        if (built.replace != null && failedOnKey(built.steps)) {
          _keepPicked = true;
        } else {
          await _clearPicked();
        }
      },
      beforeLaunch: usage?.prepare,
      afterwards: usage?.report,
      theme: themeSteps.theme,
      themePack: themeSteps.themePack,
      channel: _channelStep(ref, info?.versionCode, replace: replace),
      terms: _termsStep(ref, info?.versionCode, replace: replace),
      link: _linkStep(ref, linkCfg, info?.versionCode, replace: replace),
      linkEngine: _linkEngineStep(ref, info?.versionCode),
      comeBack: ref.read(connectionProvider.notifier).comeBack,
      build: info?.versionCode,
      replace: replace,
      replaceRetry: replace ? null : (op: () => op(replace: true), kind: kind),
      host: ref.read(connectionProvider).host,
      diagnostics: ref.read(diagnosticsProvider),
    );
    return built;
  }

  _run(context, ref, op(replace: replace));
  return true;
}

Future<void> launchOpenDash(
  BuildContext context,
  WidgetRef ref, {
  required bool viaHome,
}) async {
  final ok = await confirm(
    context,
    title: 'Start OpenDash?',
    body: kParkedWarning,
    confirm: 'Start',
  );
  if (!ok || !context.mounted) return;
  _run(context, ref, launchOps(ref.read(adbProvider), viaHome: viaHome));
}

/// Restarts OpenDash with [theme] left for it to keep as it starts.
Future<bool> applyTheme(
  BuildContext context,
  WidgetRef ref,
  String theme, {
  required bool viaHome,
  bool ask = true,
}) async {
  // Only a theme on offer to the OpenDash there now, on the channel it is
  // on: no channel goes with it.
  final status = ref.read(connectionProvider).status;
  if (status == null ||
      !themeOffered(
        theme,
        beta: status.accepts?.beta ?? false,
        build: status.openDashBuild ?? 0,
      )) {
    return false;
  }
  final name = themeName(theme);
  if (ask) {
    final ok = await confirm(
      context,
      title: 'Use $name on the scooter?',
      body: '$kParkedWarning\n\nOpenDash restarts with $name.',
      confirm: 'Use $name',
    );
    if (!ok || !context.mounted) return false;
  }
  final operation = themeOps(ref.read(adbProvider), theme, viaHome: viaHome);
  await _run(context, ref, operation);
  return operation.steps.every((step) => step.state == StepState.done);
}

/// For an OpenDash that is installed while the stock dashboard is still the
/// home screen: what an install does after installing.
Future<void> makeOpenDashHome(BuildContext context, WidgetRef ref) async {
  final ok = await confirm(
    context,
    title: 'Make OpenDash the home screen?',
    body: kParkedWarning,
    confirm: 'Make it home',
  );
  if (!ok || !context.mounted) return;
  _run(context, ref, makeHomeOps(ref.read(adbProvider)));
}

/// Brings the stock dashboard back — the recovery for a white screen after a
/// restart with no OpenDash. [viaHome] is true when the stock dash is the home app.
Future<void> launchStockDash(
  BuildContext context,
  WidgetRef ref, {
  required bool viaHome,
}) async {
  final ok = await confirm(
    context,
    title: 'Start the stock dashboard?',
    body: 'The scooter shows its own dashboard again. Nothing is removed.\n\n$kParkedWarning',
    confirm: 'Start',
  );
  if (!ok || !context.mounted) return;
  _run(context, ref, launchStockOps(ref.read(adbProvider), viaHome: viaHome));
}

/// Only while parked: OpenDash is asked first, and a scooter it sees moving
/// or charging is not restarted. The question is asked again at the tap
/// ([rebootScooterOps]).
Future<void> rebootScooter(BuildContext context, WidgetRef ref) async {
  final adb = ref.read(adbProvider);
  final vouched = await showRestartScooterDialog(context, askRestartCheck(adb));
  if (vouched == null || !context.mounted) return;
  _run(context, ref, rebootScooterOps(adb, riderVouched: vouched));
}

/// Force-stop + relaunch (launchOps does a fresh-Surface start), to recover a crashed or white-screened dashboard.
/// With the scooter low on memory, OpenDash started again may be killed as it
/// starts and come up blank: the rider is offered closing the apps using most.
Future<void> restartOpenDash(
  BuildContext context,
  WidgetRef ref, {
  required bool viaHome,
}) async {
  final adb = ref.read(adbProvider);
  final log = ref.read(appLogProvider);
  MemInfo? info;
  try {
    info = await readMemInfo(adb);
    log.add(info == null
        ? 'memory before restart: not readable'
        : 'memory before restart: ${info.availableMb} MB free of ${info.totalMb} MB');
  } catch (e) {
    log.add('memory before restart: not read (${e.runtimeType})');
  }
  if (!context.mounted) return;
  if (info != null && info.low) {
    final choice = await showLowMemoryRestartDialog(context, info, readMemoryHogs(adb));
    log.add('memory low before restart: ${choice == null ? 'cancelled' : choice.close.isEmpty ? 'restart anyway' : 'close ${choice.close.length} apps and restart'}');
    if (choice == null || !context.mounted) return;
    _run(context, ref, Operation('Starting OpenDash', [
      if (choice.close.isNotEmpty) closeAppsStep(adb, [for (final h in choice.close) h.package]),
      launchStep(adb, viaHome: viaHome),
    ]));
    return;
  }
  final ok = await confirm(
    context,
    title: 'Restart OpenDash?',
    body: 'OpenDash closes and opens again, which clears most blank or stuck screens. Nothing is lost.\n\n$kParkedWarning',
    confirm: 'Restart',
  );
  if (!ok || !context.mounted) return;
  _run(context, ref, launchOps(ref.read(adbProvider), viaHome: viaHome));
}

/// Keep the stored prior mode unless the whole uninstall succeeded, so a retry can still restore it.
Future<void> forgetPriorModeIfUninstalled(
  Operation op,
  Prefs prefs,
  String? key,
) async {
  if (key != null && !op.failed) await prefs.clearPriorScooterMode(key);
}

Future<void> uninstallOpenDash(BuildContext context, WidgetRef ref) async {
  final ok = await confirm(
    context,
    title: 'Uninstall OpenDash?',
    body:
        '$kParkedWarning\n\nOpenDash Helper is removed with it, and the stock dashboard becomes the home screen again.\n\n$_uninstallNote',
    confirm: 'Uninstall',
    danger: true,
  );
  if (!ok || !context.mounted) return;
  final prefs = ref.read(prefsProvider);
  final host = ref.read(connectionProvider).host;
  // Prior mode is stored under the device identity, so it survives the scooter's
  // address changing after we flip it to MFG. Dialing still uses the host.
  final key = ref.read(connectionProvider.notifier).deviceKey(host);
  final prior = key == null ? null : prefs.priorScooterMode(key);
  final op = uninstallOps(ref.read(adbProvider), host: host, priorMode: prior);
  await _run(context, ref, op);
  await forgetPriorModeIfUninstalled(op, prefs, key);
}

Future<void> uninstallOther(
  BuildContext context,
  WidgetRef ref,
  String pkg,
) async {
  final known = knownApps[pkg];
  final ok = await confirm(
    context,
    title: 'Uninstall ${known?.name ?? pkg}?',
    body: known == null
        ? 'This removes $pkg and its data from the scooter.'
        : 'This removes ${known.name} and its data from the scooter. '
              'You can install it again from Apps in OpenDash.',
    confirm: 'Uninstall',
    danger: true,
  );
  if (!ok || !context.mounted) return;
  _run(context, ref, uninstallOtherOps(ref.read(adbProvider), pkg));
}

/// Removes every app OpenDash warns about, and switches OpenDash Helper
/// back on, after a confirm that says all of it and what stays.
Future<void> cleanUpWarned(
  BuildContext context,
  WidgetRef ref,
  List<String> packages, {
  required bool helper,
}) async {
  final ok = await confirm(
    context,
    title: packages.length == 1 ? 'Remove this app?' : 'Remove these apps?',
    body:
        '$kParkedWarning\n\nThis:\n'
        '${[for (final p in packages) '• uninstalls $p and its data'].join('\n')}'
        '${helper ? '\n• switches OpenDash Helper back on, keeping every other accessibility service as it is' : ''}'
        '\n\nThe scooter stays in service mode if one of these apps switched it on: '
        'switching it back closes the network connection this app reaches the scooter by.',
    confirm: 'Clean up',
    danger: true,
  );
  if (!ok || !context.mounted) return;
  _run(
    context,
    ref,
    cleanUpWarnedOps(ref.read(adbProvider), packages, helper: helper),
  );
}

Future<void> updateCompanion(
  BuildContext context,
  WidgetRef ref,
  Release r,
) async {
  final api = ref.read(hostApiProvider);
  if (!await api.canInstallOnPhone()) {
    if (!context.mounted) return;
    final go = await confirm(
      context,
      title: 'Allow updates',
      body: 'Android needs your permission for this app to install its own updates. Turn on "Allow from this source", then come back.',
      confirm: 'Open settings',
    );
    if (go) await api.openInstallPermission();
    return;
  }
  if (!context.mounted) return;
  _run(
    context,
    ref,
    companionUpdateOps(
      ref.read(httpProvider),
      r,
      ref.read(downloadDirProvider),
      inspect: ref.read(inspectProvider),
      pinnedCert: kCompanionCertSha256,
      handOff: api.installOnPhone,
    ),
  );
}
