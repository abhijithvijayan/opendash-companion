import 'diagnostics.dart';
import 'firmware_block.dart';
import 'operations.dart';

/// Where OpenDash may have blocked Ola's updates, Gen 3 first: the copy in
/// force, then the factory copy (OpenDash's `StockProfile`).
const kServicesConfigPaths = [
  ['/data/vendor/ola/config/som_service_config.json', '/vendor/etc/ola/config/som_service_config.json'],
  ['/data/ola/config/som_service_config.json', '/vendor/etc/config/som_service_config.json'],
];

const kFirmwareBlockStep = "Take off OpenDash's firmware block";

const kFirmwareBlockStays =
    "Couldn't take OpenDash's firmware block off; Ola's updates stay blocked. "
    'Reinstall OpenDash to turn it off from Settings.';

/// What OpenDash left at one pair of paths, from [FirmwareBlock.readCommands].
typedef BlockTrace = ({bool locked, bool saved, bool absent});

Future<BlockTrace> _read(DiagnosticsShell shell, List<String> paths) async {
  final r = [for (final c in FirmwareBlock.readCommands(paths)) await shell.run(c)];
  final lsattr = r[2].ok ? r[2].message.trim().split(RegExp(r'\s+')).first : '';
  return (locked: lsattr.contains('i'), saved: r[3].ok, absent: r[4].ok);
}

bool _any(BlockTrace t) => t.locked || t.saved || t.absent;

/// Takes the block off wherever OpenDash left one, as OpenDash's own
/// switch does. Returns the outcome for the log (never a file's content);
/// throws [StepWarning] when a block may still be on.
Future<String> releaseFirmwareBlock(DiagnosticsShell shell) async {
  final outcomes = <String>[];
  for (final (i, paths) in kServicesConfigPaths.indexed) {
    final name = i == 0 ? 'gen3' : 'gen1/2';
    final found = await _read(shell, paths);
    if (!_any(found)) continue;
    var ran = true;
    // Apart, its failure tolerated: a head unit that cannot lock has no
    // lock to take off (Android 10 has chattr only in toybox).
    await shell.run(FirmwareBlock.unlockCommand(paths));
    for (final c in FirmwareBlock.releaseCommands(paths, saved: found.saved, absent: found.absent)) {
      if (!(await shell.run(c)).ok) {
        ran = false;
        break;
      }
    }
    final after = await _read(shell, paths);
    if (!ran || _any(after)) throw StepWarning('$name: found, release failed');
    outcomes.add('$name: released');
  }
  return outcomes.isEmpty ? 'none found' : outcomes.join('; ');
}

/// The uninstall's step: a warning, never a failure, so the uninstall goes on.
(OpStep, StepAction) firmwareBlockStep(String host, DiagnosticsShell Function(String host) connect) => (
  OpStep('firmware', kFirmwareBlockStep),
  (step, changed) async {
    DiagnosticsShell? shell;
    try {
      shell = connect(host);
      step.cause = 'firmware block: ${await releaseFirmwareBlock(shell)}';
    } on StepWarning catch (w) {
      step.cause = 'firmware block: ${w.message}';
      throw const StepWarning(kFirmwareBlockStays);
    } on DiagnosticsUnavailable catch (e) {
      // A server that runs no commands is one OpenDash could not block
      // through either: nothing of its can be there.
      if (e.reason == 'UNIMPLEMENTED') {
        step.cause = 'firmware block: service runs no commands, none possible';
        return;
      }
      step.cause = 'firmware block: unreachable (${e.reason})';
      throw const StepWarning(kFirmwareBlockStays);
    } catch (e) {
      step.cause = 'firmware block: failed (${e.runtimeType})';
      throw const StepWarning(kFirmwareBlockStays);
    } finally {
      try {
        await shell?.close();
      } catch (_) {}
    }
  },
);
