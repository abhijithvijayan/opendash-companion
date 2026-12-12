import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide StepState;

import '../adb/adb.dart';
import '../scooter/known_apps.dart' show SignerCheck;
import '../scooter/operations.dart';
import '../scooter/inbox_handoff.dart';
import '../scooter/theme_handoff.dart';
import '../state/providers.dart';
import '../state/theme_store.dart';
import '../store/pack_handoff.dart';
import '../store/store_book.dart';
import 'actions.dart';
import 'theme_picker.dart' show themePickProvider;
import 'widgets.dart';

const kInstallsAtAStop =
    'OpenDash checks it again and installs it when the scooter is stopped and unlocked.';

/// Asks before a send when the scooter cannot take it, or may not; true to go on.
Future<bool> _canSend(BuildContext context, WidgetRef ref) async {
  final conn = ref.read(connectionProvider);
  final blocked = sendBlocked(conn.connected, conn.status);
  if (blocked != null) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(blocked)));
    return false;
  }
  if (takesPacks(conn.status!)) return true;
  // An OpenDash known to be older than the first that takes themes would
  // leave them in its inbox for ever: refused. One of unknown build is asked.
  if (conn.status!.trustedBuild != null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Update OpenDash on the scooter to 0.6.0-beta.10 or later to send it themes.',
        ),
      ),
    );
    return false;
  }
  return confirm(
    context,
    title: 'Send anyway?',
    body:
        'This phone cannot tell which OpenDash the scooter has. If it is older than 0.6.0-beta.10 it cannot take themes, '
        'and nothing changes on the scooter until OpenDash is updated.',
    confirm: 'Send',
  );
}

/// Runs [send] on a link known to answer: tried first, and dialled again
/// once when dead ([ConnectionNotifier.ensureLink]). A link that stays dead,
/// or drops during [send], ends the step with [kLostScooter] (Reconnect is
/// offered) and its cause in the app's log; anything else with [failure].
Future<T> sendOverLiveLink<T>(
  ConnectionNotifier connection,
  OpStep step,
  Future<T> Function() send, {
  required String failure,
  bool warn = false,
}) async {
  Never fail(String message, String cause) {
    step.cause = cause;
    throw warn ? StepWarning(message) : StepError(message);
  }

  final dead = await connection.ensureLink();
  if (dead != null) fail(kLostScooter, dead);
  try {
    return await send();
  } on AdbFailure catch (e) {
    fail(kLostScooter, e.cause ?? e.message);
  } on StepError {
    rethrow;
  } on StepWarning {
    rethrow;
  } catch (e) {
    fail(failure, '${e.runtimeType}');
  }
}

/// One pack to send and what to remember of it.
typedef OutgoingPack = ({PackFile file, String id, int version, String name});

/// Sends [packs] to the connected scooter on the progress screen, then
/// keeps what was sent. [tryIt]: the one OpenDash tries first.
/// [galleryIndex]: the gallery's index and signature, sent with a gallery pack.
Future<void> sendPacks(
  BuildContext context,
  WidgetRef ref,
  List<OutgoingPack> packs, {
  String? tryIt,
  Future<void> Function()? afterwards,
  Future<void> Function()? staged,
  ({String json, String sig})? galleryIndex,
}) async {
  if (!await _canSend(context, ref) || !context.mounted) return;
  final adb = ref.read(adbProvider);
  final waitsForReceipt =
      ref.read(connectionProvider).status?.accepts?.themeReceipts == 1;
  final scooter = ref.read(scooterKeyProvider);
  final book = ref.read(storeBookProvider);
  final build = ref.read(connectionProvider).status?.trustedBuild;
  final refused = book.refusedAgain([for (final p in packs) p.file.sha], build);
  if (refused != null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'OpenDash refused this exact theme: ${refused.replaceFirst(RegExp(r'\.$'), '')}. Change it before sending it again.',
        ),
      ),
    );
    return;
  }
  final container = ProviderScope.containerOf(context, listen: false);
  final connection = ref.read(connectionProvider.notifier);
  final names = packs.map((p) => p.name).join(', ');
  String? sentRequest;
  var answered = false;
  late final Operation op;
  op = Operation(
    packs.length == 1 ? 'Sending ${packs.single.name}' : 'Sending themes',
    [
      (
        OpStep('send', 'Send to the scooter'),
        (step, changed) async {
          final request = await sendOverLiveLink(
            connection,
            step,
            () => packHandoff(
              adb,
              [for (final p in packs) p.file],
              tryIt: tryIt,
              galleryIndex: galleryIndex,
            ),
            failure: "Couldn't leave the theme on the scooter. Try again.",
          );
          // Stopped while it was being left there: taken back at once.
          if (step.cancelled) {
            await withdrawPending(adb, kPackPendingFile, request);
            return;
          }
          sentRequest = request;
          // In the inbox, OpenDash may take it whatever the answer: the
          // next one goes out above it.
          await staged?.call();
          if (waitsForReceipt) {
            var taken = false;
            final receipt = await waitForThemeHandoffReceipt(
              adb,
              request,
              cancelled: () => step.cancelled,
              pending: kPackPendingFile,
              onTaken: (now) {
                taken = now;
                step.detail = now
                    ? 'OpenDash is checking it…'
                    : 'Not taken yet: OpenDash takes it while the scooter is stopped and unlocked.';
                changed();
              },
            );
            answered = receipt != null;
            if (receipt == null) {
              throw StepWarning(
                taken
                    ? 'OpenDash took the theme but has not answered yet. Check the scooter screen before sending again.'
                    : 'OpenDash has not taken the theme yet. Stop and unlock the scooter; it installs it then.',
              );
            }
            final issue = packReceiptProblem(
              receipt,
              names: {for (final p in packs) p.file.sha: p.name},
              tryIt: tryIt,
            );
            final no = receipt.items
                .where((i) => i['accepted'] == false)
                .firstOrNull;
            if (no != null && build != null) {
              await book.setLastRefused(
                no['sha256']! as String,
                (no['reason'] as String?) ?? 'it was refused',
                build,
              );
            }
            if (issue != null) throw StepWarning(issue);
            step.detail = tryIt == null
                ? 'OpenDash checked and accepted the theme.'
                : 'OpenDash accepted the theme and started its 30-second trial. Tap Keep on the scooter to keep it.';
            changed();
          }
          if (scooter != null) {
            await book.recordSent(scooter, [
              for (final p in packs)
                SentPack(
                  space: p.file.space,
                  id: p.id,
                  version: p.version,
                  sha256: p.file.sha,
                  name: p.name,
                ),
            ]);
          }
          container.invalidate(themeUpdatesProvider);
          await afterwards?.call();
        },
      ),
    ],
    doneNote:
        'Sent $names. $kInstallsAtAStop${tryIt == null ? '' : ' Then it starts a 30-second trial: tap Keep on the scooter to keep it.'}',
    viewLivePreview: tryIt != null,
    cleanup: () async {
      if (!op.cancelled || answered) return;
      final request = sentRequest;
      op.cancelNote = stoppedSendNote(
        request,
        request != null &&
            await withdrawPending(adb, kPackPendingFile, request),
      );
    },
  );
  await runOperation(context, ref, op);
  // Its 30-second trial is over by then: Keep or not, the theme in use is
  // read again so the Themes tab shows (and offers to rate) the right one.
  if (tryIt != null && op.steps.every((s) => s.state == StepState.done)) {
    container.read(afterTrialProvider.notifier).schedule();
  }
}

/// When the scooter is read again after a trial send.
const kAfterTrial = Duration(seconds: 35);

/// Reads the scooter again [kAfterTrial] after a trial send; the timer goes
/// with the app.
class AfterTrial extends Notifier<void> {
  Timer? _timer;

  @override
  void build() => ref.onDispose(() => _timer?.cancel());

  void schedule() {
    _timer?.cancel();
    _timer = Timer(kAfterTrial, () {
      final c = ref.read(connectionProvider);
      if (c.connected && !c.busy && !ref.read(operationProvider.notifier).running) {
        ref.read(connectionProvider.notifier).refresh();
      }
    });
  }
}

final afterTrialProvider = NotifierProvider<AfterTrial, void>(AfterTrial.new);

/// Downloads and sends an official gallery theme the scooter may no longer
/// have installed. OpenDash checks it again, then starts its normal trial.
Future<void> sendGalleryTheme(
  BuildContext context,
  WidgetRef ref,
  String id, {
  required int? scooterBuild,
  required bool beta,
}) async {
  final name = themeName(id);
  final ok = await confirm(
    context,
    title: 'Send and try $name?',
    body:
        '$kParkedWarning\n\nThe companion checks the gallery pack, and OpenDash checks it again before installing it. '
        'OpenDash then starts a 30-second trial. Tap Keep on the scooter to keep it.',
    confirm: 'Send and try',
  );
  if (!ok || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(
    SnackBar(
      content: Text('Getting $name from the OpenDash gallery…'),
      duration: const Duration(minutes: 1),
    ),
  );
  final GalleryThemeResult result;
  try {
    result = await ref
        .read(sourcesProvider.notifier)
        .prepareGalleryTheme(id, scooterBuild: scooterBuild, beta: beta);
  } catch (_) {
    if (!context.mounted) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(
        content: Text('The gallery could not be reached. Try again later.'),
      ),
    );
    return;
  }
  if (!context.mounted) return;
  messenger.hideCurrentSnackBar();
  final theme = result.theme;
  if (theme == null) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.error ?? 'Could not get that theme from the OpenDash gallery.',
        ),
      ),
    );
    return;
  }
  await sendPacks(
    context,
    ref,
    [
      (
        file: theme.file,
        id: theme.id,
        version: theme.version,
        name: theme.name,
      ),
    ],
    tryIt: theme.file.sha,
    galleryIndex: theme.index,
  );
}

/// The first OpenDash that removes a picture this app left under Classic or
/// Apex (0.6.0-beta.20): an older one refuses the request.
const kOpenDashPictureRemoveBuild = 59970;

/// Whether the scooter's OpenDash can remove an old Classic or Apex picture.
bool offersWallpaperRemoval(ScooterStatus? s) =>
    s != null &&
    s.openDashSigner == SignerCheck.genuine &&
    (s.trustedBuild ?? 0) >= kOpenDashPictureRemoveBuild &&
    s.accepts?.themeReceipts == 1;

/// Clears the wallpaper older Companion builds put under Classic and Apex
/// (new ones are named theme packs), then restarts OpenDash with Classic:
/// one operation, asked first as any restart is.
Future<void> removeOldWallpapers(BuildContext context, WidgetRef ref) async {
  if (!offersWallpaperRemoval(ref.read(connectionProvider).status)) return;
  if (!await confirm(
        context,
        title: 'Remove your old wallpaper?',
        body:
            '$kParkedWarning\n\nThis removes the picture an older version of this app put under Classic and Apex, '
            'and OpenDash restarts with Classic. Themes you made stay installed.',
        confirm: 'Remove',
      ) ||
      !context.mounted) {
    return;
  }
  final adb = ref.read(adbProvider);
  final connection = ref.read(connectionProvider.notifier);
  (OpStep, StepAction) clear(String theme, String name) => (
    OpStep('clear-$theme', 'Clear the $name wallpaper'),
    (step, changed) async {
      final request = await sendOverLiveLink(
        connection,
        step,
        () => ownPictureHandoff(
          adb,
          theme: theme,
          remove: const ['dash', 'lock'],
        ),
        failure: "Couldn't leave the request on the scooter. Try again.",
      );
      final receipt = await waitForThemeHandoffReceipt(
        adb,
        request,
        cancelled: () => step.cancelled,
      );
      if (receipt == null) {
        throw const StepError(
          'OpenDash has not confirmed the change. Stop and unlock the scooter, then try again.',
        );
      }
      final issue = pictureReceiptProblem(
        receipt,
        parts: const ['dash', 'lock'],
      );
      if (issue != null) throw StepWarning(issue);
      step.detail = 'Removed.';
      changed();
    },
  );
  final classic = themeOps(adb, 'classic', viaHome: false);
  await runOperation(
    context,
    ref,
    Operation(
      'Removing your Classic wallpaper',
      [
        clear('classic', 'Classic'),
        clear('apex', 'Apex'),
        for (final (i, step) in classic.steps.indexed)
          (step, classic.actionAt(i)),
      ],
      doneNote: 'The old wallpaper is gone and OpenDash is on Classic.',
    ),
  );
  if (context.mounted) ref.read(themePickProvider.notifier).set('classic');
}
