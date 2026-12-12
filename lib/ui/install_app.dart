import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../adb/adb.dart';
import '../adb/adb_api.g.dart';
import '../scooter/app_file.dart';
import '../scooter/app_install.dart';
import '../scooter/catalog.dart';
import '../state/providers.dart';
import 'actions.dart' show runOperation;

/// "Signed by …": the certificate's common name, else the start of its
/// SHA-256 as a fingerprint.
String signedBy(ApkInfo info) {
  final name = info.signerName;
  if (name != null && name.isNotEmpty) return name;
  final cert = info.certSha256.lastOrNull;
  if (cert == null || cert.length < 16) return 'unknown';
  return [for (var i = 0; i < 16; i += 2) cert.substring(i, i + 2).toUpperCase()].join(':');
}

/// The one sheet before an install: what the app is, who signed it, and
/// that OpenDash hasn't checked it. Pops true for Install.
class AppInstallSheet extends StatelessWidget {
  const AppInstallSheet({super.key, required this.info, this.obb = false, this.onScooter, this.older = false});
  final ApkInfo info;

  /// The version the scooter has, when it has the app.
  final String? onScooter;

  /// The file is older than the scooter's copy: Install goes back to it.
  final bool older;

  /// The bundle carried game data, which is left out.
  final bool obb;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final version = info.versionName.isEmpty ? '${info.versionCode}' : info.versionName;
    // Scrolls when large text makes it taller than the screen.
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(info.label ?? info.packageName, style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          // A package name may break only after a dot, never mid-word.
          Text(info.packageName.replaceAll('.', '.​'), style: muted),
          const SizedBox(height: 12),
          Text('Version $version', style: t.textTheme.bodyLarge),
          const SizedBox(height: 2),
          Text('Signed by ${signedBy(info)}', key: const ValueKey('signed-by'), style: t.textTheme.bodyLarge),
          if (onScooter != null || older) ...[
            const SizedBox(height: 2),
            Text(
              older
                  ? 'This is older than the version on the scooter${onScooter == null ? '' : ' ($onScooter)'}.'
                  : 'On the scooter: $onScooter',
              key: const ValueKey('on-scooter'),
              style: t.textTheme.bodyLarge,
            ),
          ],
          const SizedBox(height: 12),
          Text("Not from the OpenDash Store: OpenDash hasn't checked this app.", style: muted),
          if (obb) ...[
            const SizedBox(height: 6),
            Text('The game data in this file is left out.', style: muted),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel'))),
            const SizedBox(width: 12),
            Expanded(child: FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(older ? 'Install older version' : 'Install'))),
          ]),
        ]),
      ),
    );
  }
}

/// Why the app won't be installed, and nothing to tap but OK.
class AppRefusedSheet extends StatelessWidget {
  const AppRefusedSheet({super.key, required this.message, this.title = "Can't install this app"});
  final String message;
  final String title;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    // Scrolls when large text makes it taller than the screen.
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          Text(message, style: t.textTheme.bodyLarge?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 20),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))),
        ]),
      ),
    );
  }
}

Future<T?> _sheet<T>(BuildContext context, Widget child) =>
    showModalBottomSheet<T>(context: context, showDragHandle: true, isScrollControlled: true, builder: (_) => child);

/// What was read from the picked file before anything is asked.
typedef _Read = ({AppVerdict verdict, AppFile? file, ApkInfo? info, List<ApkPiece> send, ScooterCopy scooter});

Future<_Read> _read(WidgetRef ref, String picked, Directory work) async {
  // Android's parser logs the path it reads: the picker's copy keeps the
  // rider's file name, so it is moved to a neutral one first.
  final path = await _neutral(picked, work);
  final AppFile file;
  try {
    file = await openAppFile(path, work);
  } on AppFileError catch (e) {
    return (verdict: refusedFile(e.problem), file: null, info: null, send: const <ApkPiece>[], scooter: ScooterCopy.none);
  }
  final base = file.pieces.where((p) => p.isBase).firstOrNull;
  final info = base == null ? null : await ref.read(inspectProvider)(base.path);
  final adb = ref.read(adbProvider);
  final pkg = info?.packageName;
  final scooter = pkg == null ? ScooterCopy.none : await readScooterCopy(adb, pkg);
  final verdict = decideAppInstall(
    pieces: file.pieces,
    base: info,
    flagged: CompanionCatalog.flagged,
    scooter: scooter,
    otaShieldSigner: CompanionCatalog.byPackage[kOtaShieldPackage]?.signer,
  );
  final send = file.pieces.length > 1 ? piecesFor(file.pieces, await readAbis(adb)) : file.pieces;
  return (verdict: verdict, file: file, info: info, send: send, scooter: scooter);
}

Future<String> _neutral(String picked, Directory work) async {
  final to = '${work.path}/picked';
  try {
    await File(picked).rename(to);
  } on FileSystemException {
    await File(picked).copy(to);
  }
  return to;
}

/// Runs [work] behind a small "Reading the app…" dialog.
Future<T> _whileReading<T>(BuildContext context, Future<T> Function() work) async {
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
          SizedBox(width: 20),
          Expanded(child: Text('Reading the app…')),
        ]),
      ),
    ),
  );
  try {
    return await work();
  } finally {
    nav.pop();
  }
}

/// "Install an app": an APK or a bundle the rider picks on their phone,
/// onto the scooter. The picker's copy and the pieces taken out of a bundle
/// are removed when this ends, however it ends.
Future<void> installAnApp(BuildContext context, WidgetRef ref) async {
  if (!ref.read(actionsEnabledProvider)) return;
  final log = ref.read(appLogProvider);
  final picked = await FilePicker.platform.pickFiles(type: FileType.any);
  final path = picked?.files.single.path;
  Directory? work;
  Future<void> cleanUp() async {
    try {
      await work?.delete(recursive: true);
    } catch (_) {}
    try {
      await FilePicker.platform.clearTemporaryFiles();
    } catch (_) {}
  }

  var handedOver = false;
  try {
    if (path == null) return;
    final dir = work = await Directory.systemTemp.createTemp('app-install');
    if (!context.mounted || !ref.read(actionsEnabledProvider)) return;
    final _Read r;
    try {
      r = await _whileReading(context, () => _read(ref, path, dir));
    } on AdbFailure catch (e) {
      log.add(describeAppInstall(outcome: 'not read (${e.cause ?? 'no connection'})'));
      if (context.mounted) await _sheet<void>(context, AppRefusedSheet(title: "Couldn't read the app", message: e.message));
      return;
    }
    if (!context.mounted) return;
    final info = r.info;
    String line(String outcome, {bool sending = false}) => describeAppInstall(
        package: info?.packageName,
        versionCode: info?.versionCode,
        pieces: r.file?.pieces.length,
        sent: sending ? r.send.length : null,
        outcome: outcome);
    final verdict = r.verdict;
    if (verdict is Refuse || info == null) {
      final refusal = verdict is Refuse ? verdict : const Refuse(Refusal.unreadable, kUnreadable);
      log.add(line('refused (${refusal.kind.name})'));
      await _sheet<void>(context, AppRefusedSheet(title: refusalTitle(refusal.kind), message: refusal.message));
      return;
    }
    final downgrade = verdict is ConfirmDowngrade;
    final go = await _sheet<bool>(
      context,
      AppInstallSheet(
        info: info,
        obb: r.file?.hadObb ?? false,
        onScooter: r.scooter.installed ? r.scooter.versionName ?? '${r.scooter.versionCode ?? 'unknown version'}' : null,
        older: downgrade,
      ),
    );
    if (go != true || !context.mounted) {
      log.add(line(downgrade ? 'downgrade not confirmed' : 'not confirmed'));
      return;
    }
    final name = info.label ?? info.packageName;
    if (!ref.read(actionsEnabledProvider)) return;
    final op = appInstallOps(
      ref.read(adbProvider),
      [for (final p in r.send) p.path],
      downgrade: downgrade,
      doneNote: "Installed $name. It's in Apps on the scooter.",
      cleanup: cleanUp,
    );
    handedOver = true;
    await runOperation(context, ref, op);
    final step = op.steps.first;
    if (!op.failed && !op.cancelled && info.label != null) await ref.read(prefsProvider).rememberInstalledLabel(info.packageName, info.label!);
    log.add(line(sending: true, op.cancelled
        ? 'stopped'
        : op.failed
        ? 'failed${step.cause == null ? '' : ' [${step.cause}]'}'
        : downgrade
        ? 'installed (older version)'
        : 'installed'));
  } finally {
    if (!handedOver) await cleanUp();
  }
}
