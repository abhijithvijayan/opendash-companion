import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide StepState;

import '../adb/adb.dart';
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
  ({String json, String sig})? galleryIndex,
}) async {
  if (!await _canSend(context, ref) || !context.mounted) return;
  final adb = ref.read(adbProvider);
  final waitsForReceipt =
      ref.read(connectionProvider).status?.accepts?.themeReceipts == 1;
  final scooter = ref.read(scooterKeyProvider);
  final book = ref.read(storeBookProvider);
  final container = ProviderScope.containerOf(context, listen: false);
  final connection = ref.read(connectionProvider.notifier);
  final names = packs.map((p) => p.name).join(', ');
  await runOperation(
    context,
    ref,
    Operation(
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
            if (waitsForReceipt) {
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
                names: {for (final p in packs) p.file.sha: p.name},
                tryIt: tryIt,
              );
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
    ),
  );
}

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

/// Legacy recovery path for wallpaper overrides created by older Companion
/// builds. New wallpapers use named theme packs and never target stock IDs.
Future<bool> _sendOwnPicture(
  BuildContext context,
  WidgetRef ref, {
  required String theme,
  Uint8List? dash,
  Uint8List? lock,
  List<String> remove = const [],
  required double extra,
  required String side,
}) async {
  if (!await _canSend(context, ref) || !context.mounted) return false;
  final adb = ref.read(adbProvider);
  final connection = ref.read(connectionProvider.notifier);
  final waitsForReceipt =
      ref.read(connectionProvider).status?.accepts?.themeReceipts == 1;
  final parts = [...remove, if (dash != null) 'dash', if (lock != null) 'lock'];
  final operation = Operation(
    remove.isEmpty
        ? 'Sending your picture'
        : 'Restoring the original dashboard',
    [
      (
        OpStep(
          'send',
          remove.isEmpty ? 'Send to the scooter' : 'Clear wallpaper',
        ),
        (step, changed) async {
          final request = await sendOverLiveLink(
            connection,
            step,
            () => ownPictureHandoff(
              adb,
              theme: theme,
              dash: dash,
              lock: lock,
              remove: remove,
              extra: extra,
              side: side,
            ),
            failure: "Couldn't leave the request on the scooter. Try again.",
          );
          if (waitsForReceipt) {
            final receipt = await waitForThemeHandoffReceipt(
              adb,
              request,
              cancelled: () => step.cancelled,
            );
            if (receipt == null) {
              throw const StepWarning(
                'OpenDash has not confirmed the change. Stop and unlock the scooter, then check its screen before trying again.',
              );
            }
            final issue = pictureReceiptProblem(receipt, parts: parts);
            if (issue != null) throw StepWarning(issue);
            step.detail = remove.isEmpty
                ? 'OpenDash checked and accepted your picture.'
                : 'OpenDash removed the selected wallpaper.';
            changed();
          }
        },
      ),
    ],
    doneNote: remove.isEmpty
        ? 'Sent. $kInstallsAtAStop It shows under ${theme == 'apex' ? 'Apex' : 'Classic'} once that theme is in use.'
        : 'Wallpaper cleared. The bundled Classic theme is still intact.',
  );
  await runOperation(context, ref, operation);
  return operation.steps.every((step) => step.state == StepState.done);
}

/// Removes both legacy stock wallpaper overrides, then selects the bundled
/// Classic theme. The two app-owned operations keep the picture removal
/// confirmed before the theme switch is offered.
Future<void> restoreClassicTheme(BuildContext context, WidgetRef ref) async {
  if (!await confirm(
        context,
        title: 'Restore the original Classic theme?',
        body: 'This removes wallpaper overrides from Classic and selects the bundled Classic theme. Themes you created remain installed.',
        confirm: 'Restore Classic',
      ) ||
      !context.mounted) {
    return;
  }
  final removed = await _sendOwnPicture(
    context,
    ref,
    theme: 'classic',
    remove: const ['dash', 'lock'],
    extra: 0,
    side: 'both',
  );
  if (!removed || !context.mounted) return;
  final applied = await applyTheme(
    context,
    ref,
    'classic',
    viaHome: false,
    ask: false,
  );
  if (applied) ref.read(themePickProvider.notifier).set('classic');
}
