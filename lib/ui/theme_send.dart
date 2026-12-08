import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/operations.dart';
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
            try {
              await packHandoff(adb, [for (final p in packs) p.file], tryIt: tryIt, galleryIndex: galleryIndex);
            } catch (_) {
              throw const StepError("Couldn't leave the theme on the scooter. Check the connection and try again.");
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

/// Sends the rider's own picture under Classic or Apex.
Future<void> sendOwnPicture(BuildContext context, WidgetRef ref,
    {required String theme, Uint8List? dash, Uint8List? lock, required double extra, required String side}) async {
  if (!await _canSend(context, ref) || !context.mounted) return;
  final adb = ref.read(adbProvider);
  await runOperation(
    context,
    ref,
    Operation(
      'Sending your picture',
      [
        (
          OpStep('send', 'Send to the scooter'),
          (step, changed) async {
            try {
              await ownPictureHandoff(adb, theme: theme, dash: dash, lock: lock, extra: extra, side: side);
            } catch (_) {
              throw const StepError("Couldn't leave the picture on the scooter. Check the connection and try again.");
            }
          },
        ),
      ],
      doneNote: 'Sent. $kInstallsAtAStop It shows under ${theme == 'apex' ? 'Apex' : 'Classic'} once that theme is in use.',
    ),
  );
}
