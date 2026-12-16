import 'diagnostics.dart';
import 'firmware_block.dart';
import 'firmware_block_cleanup.dart' show kServicesConfigPaths;
import 'operations.dart';

/// Whether OpenDash's block on Ola's firmware updates holds, as read from
/// the head unit's diagnostics service.
enum FirmwareBlockState {
  /// Both thresholds at 101 in the /data copy, and the copy locked.
  locked,

  /// Blocked, but the copy is not locked (a head unit that cannot lock).
  unlocked,

  /// The copy in force (/data, else /vendor) lets Ola's updates through.
  off,

  /// No copy could be read, or none is one OpenDash understands.
  unknown,

  /// The service is unreachable or runs no commands.
  unavailable,
}

/// Read-only: sends nothing but [FirmwareBlock.readCommands]' reads, Gen 3
/// paths first, and takes the first pair with a readable copy.
Future<FirmwareBlockState> readFirmwareBlock(DiagnosticsShell shell) async {
  try {
    for (final paths in kServicesConfigPaths) {
      final reads = FirmwareBlock.readCommands(paths);
      final data = await shell.run(reads[0]);
      if (data.ok) {
        final config = ServicesConfig.parse(data.message);
        if (config == null) return FirmwareBlockState.unknown;
        if (!config.blocked) return FirmwareBlockState.off;
        final attr = await shell.run(reads[2]);
        final flags = attr.ok ? attr.message.trim().split(RegExp(r'\s+')).first : '';
        return flags.contains('i') ? FirmwareBlockState.locked : FirmwareBlockState.unlocked;
      }
      final vendor = await shell.run(reads[1]);
      if (vendor.ok) {
        final config = ServicesConfig.parse(vendor.message);
        if (config == null) return FirmwareBlockState.unknown;
        return config.blocked ? FirmwareBlockState.unlocked : FirmwareBlockState.off;
      }
    }
    return FirmwareBlockState.unknown;
  } on DiagnosticsUnavailable {
    return FirmwareBlockState.unavailable;
  }
}

/// [readFirmwareBlock] over its own connection to [host], closed after.
/// Any failure to reach the service counts as [FirmwareBlockState.unavailable].
Future<FirmwareBlockState> readFirmwareBlockAt(String host, DiagnosticsShell Function(String host) connect) async {
  DiagnosticsShell? shell;
  try {
    shell = connect(host);
    return await readFirmwareBlock(shell);
  } catch (_) {
    return FirmwareBlockState.unavailable;
  } finally {
    try {
      await shell?.close();
    } catch (_) {}
  }
}

/// The scooter screen's row, or null where it is hidden.
String? firmwareBlockRowText(FirmwareBlockState? s) => switch (s) {
  FirmwareBlockState.locked => 'Blocked',
  FirmwareBlockState.unlocked => 'Blocked (not locked)',
  FirmwareBlockState.off => 'Not blocked',
  FirmwareBlockState.unknown => 'Unknown',
  FirmwareBlockState.unavailable || null => null,
};

const kFirmwareCheckStep = "Check Ola's firmware updates are blocked";
const kFirmwareBlocked = "Ola's firmware updates are blocked.";
const kFirmwareBlockedUnlocked = "Blocked, but this scooter can't lock the setting; OpenDash re-checks it every hour.";
const kFirmwareNotBlockedYet = 'Not blocked yet. On the scooter, check Settings → Help & updates.';
const kFirmwareWaiting = 'Waiting for OpenDash to block them. This can take a minute.';
const kFirmwareCheckLost =
    'Lost the connection to the scooter before this could be checked. On the scooter, check Settings → Help & updates.';
const kFirmwareUnreadable = "This scooter's diagnostics service can't be read from the phone.";

const _lostReads = 3;

/// The last step of an install or update: OpenDash puts the block on a few
/// seconds after it starts, so the copy is read every [every] for up to
/// [within]. A service that answered before and stops answering is a lost
/// connection: [_lostReads] reads in a row (each can take 10 s) and it is
/// said so. A warning at worst, never a failure.
(OpStep, StepAction) firmwareCheckStep(
  String host,
  DiagnosticsShell Function(String host) connect, {
  Duration every = const Duration(seconds: 5),
  Duration within = const Duration(seconds: 60),
  Future<void> Function(Duration) pause = Future<void>.delayed,
}) => (
  OpStep('firmware-check', kFirmwareCheckStep),
  (step, changed) async {
    var waited = Duration.zero;
    var polls = 0;
    var lost = 0;
    FirmwareBlockState? answered;
    var last = FirmwareBlockState.unknown;
    while (true) {
      polls++;
      last = await readFirmwareBlockAt(host, connect);
      if (step.cancelled) return;
      if (last == FirmwareBlockState.unavailable) {
        if (answered == null || ++lost >= _lostReads) break;
      } else {
        if (last != FirmwareBlockState.off && last != FirmwareBlockState.unknown) break;
        lost = 0;
        answered = last;
      }
      if (waited + every > within) break;
      if (step.detail == null) {
        step.detail = kFirmwareWaiting;
        changed();
      }
      await pause(every);
      if (step.cancelled) return;
      waited += every;
    }
    step.cause = 'firmware block: ${last.name} after $polls reads'
        '${last == FirmwareBlockState.unavailable && answered != null ? ', ${answered.name} before' : ''}';
    switch (last) {
      case FirmwareBlockState.locked:
        step.detail = kFirmwareBlocked;
      case FirmwareBlockState.unlocked:
        step.detail = kFirmwareBlockedUnlocked;
      case FirmwareBlockState.unavailable:
        if (answered != null) throw const StepWarning(kFirmwareCheckLost);
        step.detail = kFirmwareUnreadable;
      case FirmwareBlockState.off || FirmwareBlockState.unknown:
        throw const StepWarning(kFirmwareNotBlockedYet);
    }
    changed();
  },
);
