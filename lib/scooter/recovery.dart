import '../adb/adb.dart';
import 'ids.dart';

/// A component the companion keeps present on the scooter for a working
/// OpenDash install. Riders sometimes remove one by hand in Android's settings;
/// recovery puts it back.
enum ManagedComponent { openDash, helper }

String componentPackage(ManagedComponent c) => switch (c) {
  ManagedComponent.openDash => kOpenDashPackage,
  ManagedComponent.helper => kHelperPackage,
};

/// Whether [pkg] is installed on the scooter, by the same `pm path` check the
/// install steps use. A link error propagates so the caller can tell "absent"
/// from "couldn't check".
Future<bool> packagePresent(Adb adb, String pkg) async {
  final r = await adb.shell('pm path $pkg');
  return r.output.contains('package:');
}

/// Which managed components are absent and should be offered for (re)install,
/// in install order (OpenDash before its helper). Only components in [managed]
/// are checked. A component whose check fails mid-scan is treated as present,
/// so a flaky link never triggers a surprise reinstall.
Future<List<ManagedComponent>> missingComponents(
  Adb adb, {
  Set<ManagedComponent> managed = const {ManagedComponent.openDash, ManagedComponent.helper},
}) async {
  final missing = <ManagedComponent>[];
  for (final c in ManagedComponent.values) {
    if (!managed.contains(c)) continue;
    try {
      if (!await packagePresent(adb, componentPackage(c))) missing.add(c);
    } on AdbFailure {
      // Couldn't check — assume present rather than surprise the rider.
    }
  }
  return missing;
}

/// What the companion should do about [missing].
enum RecoveryAction {
  /// The set is whole.
  none,

  /// OpenDash is fine; just put its helper back.
  helperOnly,

  /// OpenDash itself is gone; set the whole dashboard up again in one go.
  fullSetup,
}

RecoveryAction recoveryFor(List<ManagedComponent> missing) {
  if (missing.contains(ManagedComponent.openDash)) return RecoveryAction.fullSetup;
  if (missing.contains(ManagedComponent.helper)) return RecoveryAction.helperOnly;
  return RecoveryAction.none;
}
