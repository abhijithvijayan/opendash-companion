import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/operations.dart';
import '../scooter/inbox_handoff.dart';
import '../scooter/theme_handoff.dart';
import '../state/providers.dart';
import '../state/theme_store.dart';
import '../store/pack_handoff.dart';
import '../store/store_book.dart';
import 'actions.dart';
import 'widgets.dart';

const kInstallsAtAStop = 'OpenDash checks it again and installs it when the scooter is stopped and unlocked.';

/// Asks before a send when the scooter cannot take it, or may not; true to go on.
Future<bool> _canSend(BuildContext context, WidgetRef ref) async {
  final conn = ref.read(connectionProvider);
  final blocked = sendBlocked(conn.connected, conn.status);
  if (blocked != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(blocked)));
    return false;
  }
  if (takesPacks(conn.status!)) return true;
  // An OpenDash known to be older than the first that takes themes would
  // leave them in its inbox for ever: refused. One of unknown build is asked.
  if (conn.status!.trustedBuild != null) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Update OpenDash on the scooter to 0.6.0-beta.10 or later to send it themes.')));
    return false;
  }
  return confirm(
    context,
    title: 'Send anyway?',
    body: 'This phone cannot tell which OpenDash the scooter has. If it is older than 0.6.0-beta.10 it cannot take themes, '
        'and nothing changes on the scooter until OpenDash is updated.',
    confirm: 'Send',
  );
}

/// One pack to send and what to remember of it.
typedef OutgoingPack = ({PackFile file, String id, int version, String name});

/// Sends [packs] to the connected scooter on the progress screen, then
/// keeps what was sent. [tryIt]: the one OpenDash tries first.
/// [galleryIndex]: the gallery's index and signature, sent with a gallery pack.
Future<void> sendPacks(BuildContext context, WidgetRef ref, List<OutgoingPack> packs,
    {String? tryIt, Future<void> Function()? afterwards, ({String json, String sig})? galleryIndex}) async {
  if (!await _canSend(context, ref) || !context.mounted) return;
  final adb = ref.read(adbProvider);
  final waitsForReceipt = ref.read(connectionProvider).status?.accepts?.themeReceipts == 1;
  final scooter = ref.read(scooterKeyProvider);
  final book = ref.read(storeBookProvider);
  final container = ProviderScope.containerOf(context, listen: false);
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
            late final String request;
            try {
              request = await packHandoff(adb, [for (final p in packs) p.file], tryIt: tryIt, galleryIndex: galleryIndex);
            } catch (_) {
              throw const StepError("Couldn't leave the theme on the scooter. Check the connection and try again.");
            }
            if (waitsForReceipt) {
              final receipt = await waitForThemeHandoffReceipt(adb, request, cancelled: () => step.cancelled);
              if (receipt == null) throw const StepWarning('OpenDash has not confirmed the theme. If the scooter is moving or locked, stop and unlock it; check the scooter screen before sending again.');
              final issue = packReceiptProblem(receipt, names: {for (final p in packs) p.file.sha: p.name}, tryIt: tryIt);
              if (issue != null) throw StepWarning(issue);
              step.detail = tryIt == null
                  ? 'OpenDash checked and accepted the theme.'
                  : 'OpenDash accepted the theme and started its 30-second trial. Tap Keep on the scooter to keep it.';
              changed();
            }
            if (scooter != null) {
              await book.recordSent(scooter, [
                for (final p in packs) SentPack(space: p.file.space, id: p.id, version: p.version, sha256: p.file.sha, name: p.name),
              ]);
            }
            container.invalidate(themeUpdatesProvider);
            await afterwards?.call();
          },
        ),
      ],
      doneNote: 'Sent $names. $kInstallsAtAStop${tryIt == null ? '' : ' Then it starts a 30-second trial: tap Keep on the scooter to keep it.'}',
    ),
  );
}

/// Downloads and sends an official gallery theme the scooter may no longer
/// have installed. OpenDash checks it again, then starts its normal trial.
Future<void> sendGalleryTheme(BuildContext context, WidgetRef ref, String id, {required int? scooterBuild, required bool beta}) async {
  final name = themeName(id);
  final ok = await confirm(
    context,
    title: 'Send and try $name?',
    body: '$kParkedWarning\n\nThe companion checks the gallery pack, and OpenDash checks it again before installing it. '
        'OpenDash then starts a 30-second trial. Tap Keep on the scooter to keep it.',
    confirm: 'Send and try',
  );
  if (!ok || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(SnackBar(content: Text('Getting $name from the OpenDash gallery…'), duration: const Duration(minutes: 1)));
  final GalleryThemeResult result;
  try {
    result = await ref.read(sourcesProvider.notifier).prepareGalleryTheme(id, scooterBuild: scooterBuild, beta: beta);
  } catch (_) {
    if (!context.mounted) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(const SnackBar(content: Text('The gallery could not be reached. Try again later.')));
    return;
  }
  if (!context.mounted) return;
  messenger.hideCurrentSnackBar();
  final theme = result.theme;
  if (theme == null) {
    messenger.showSnackBar(SnackBar(content: Text(result.error ?? 'Could not get that theme from the OpenDash gallery.')));
    return;
  }
  await sendPacks(
    context,
    ref,
    [(file: theme.file, id: theme.id, version: theme.version, name: theme.name)],
    tryIt: theme.file.sha,
    galleryIndex: theme.index,
  );
}

/// Sends the rider's own picture under Classic or Apex.
Future<void> sendOwnPicture(BuildContext context, WidgetRef ref,
    {required String theme, Uint8List? dash, Uint8List? lock, required double extra, required String side}) async {
  if (!await _canSend(context, ref) || !context.mounted) return;
  final adb = ref.read(adbProvider);
  final waitsForReceipt = ref.read(connectionProvider).status?.accepts?.themeReceipts == 1;
  final parts = [if (dash != null) 'dash', if (lock != null) 'lock'];
  await runOperation(
    context,
    ref,
    Operation(
      'Sending your picture',
      [
        (
          OpStep('send', 'Send to the scooter'),
          (step, changed) async {
            late final String request;
            try {
              request = await ownPictureHandoff(adb, theme: theme, dash: dash, lock: lock, extra: extra, side: side);
            } catch (_) {
              throw const StepError("Couldn't leave the picture on the scooter. Check the connection and try again.");
            }
            if (waitsForReceipt) {
              final receipt = await waitForThemeHandoffReceipt(adb, request, cancelled: () => step.cancelled);
              if (receipt == null) throw const StepWarning('OpenDash has not confirmed your picture. If the scooter is moving or locked, stop and unlock it; check the scooter screen before sending again.');
              final issue = pictureReceiptProblem(receipt, parts: parts);
              if (issue != null) throw StepWarning(issue);
              step.detail = 'OpenDash checked and accepted your picture.';
              changed();
            }
          },
        ),
      ],
      doneNote: 'Sent. $kInstallsAtAStop It shows under ${theme == 'apex' ? 'Apex' : 'Classic'} once that theme is in use.',
    ),
  );
}
