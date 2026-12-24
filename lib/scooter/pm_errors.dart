import 'ids.dart';

const kInstallKeyDiffers = 'A build signed by a different key is installed, so Android won\'t install over it.';

const kForeignHelperRemoved = 'Removed an OpenDash Helper signed by someone else, which blocked the install.';

/// A copy of OpenDash Helper not signed by OpenDash, which the install could
/// not remove by itself.
const kForeignHelperBlocks =
    "An OpenDash Helper that isn't OpenDash's is on the scooter, and Android won't install OpenDash beside it. "
    'Remove OpenDash Helper from the list of apps, then install again.';

/// Another app declares a permission OpenDash declares.
const kPermissionTaken =
    "Another app on the scooter uses a permission under OpenDash's name, and Android won't install OpenDash beside it. "
    'Remove any app that copies OpenDash, then install again.';

/// The package that already owns the permission an install tried to
/// declare (`INSTALL_FAILED_DUPLICATE_PERMISSION: … already owned by <pkg>`).
String? duplicatePermissionOwner(String raw) {
  if (!raw.contains('INSTALL_FAILED_DUPLICATE_PERMISSION')) return null;
  return RegExp(r'already owned by ([A-Za-z0-9_.]+)').firstMatch(raw)?.group(1);
}

String explainInstallFailure(String raw) {
  final code = RegExp(r'(INSTALL_[A-Z_]+)').firstMatch(raw)?.group(1);
  if (code == null) {
    final first = raw.split('\n').first.trim();
    return 'Install failed: $first';
  }
  if (code == 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') return kInstallKeyDiffers;
  if (code == 'INSTALL_FAILED_DUPLICATE_PERMISSION') {
    return duplicatePermissionOwner(raw) == kHelperPackage ? kForeignHelperBlocks : kPermissionTaken;
  }
  if (code == 'INSTALL_FAILED_VERSION_DOWNGRADE') return 'The scooter already has a newer build.';
  if (code == 'INSTALL_FAILED_INSUFFICIENT_STORAGE') return 'The scooter is out of storage.';
  if (code.startsWith('INSTALL_PARSE_FAILED_')) return 'The APK is damaged or not an app.';
  return 'Install failed: $code';
}

/// The installer gave no verdict: its own process died or the link did while
/// it worked (`cmd: Failure calling service package: Broken pipe (32)`). The
/// install may have gone through all the same.
bool installAnswerLost(String raw) {
  if (raw.contains('INSTALL_')) return false;
  final said = raw.replaceAll('Install failed:', '').trim();
  return said.isEmpty || RegExp(r"Broken pipe|Failure calling service|Can't find service|^cmd:").hasMatch(said);
}

/// [explainInstallFailure] for an app the rider chose, not OpenDash: the
/// installer's code in plain words.
/// [downgrade]: the rider chose to go back to an older version.
String explainAppInstallFailure(String raw, {bool downgrade = false}) {
  final code = installFailureCode(raw);
  if (code == null) {
    final first = raw.split('\n').first.trim();
    return first.isEmpty ? "Android didn't install it." : "Android didn't install it: $first";
  }
  return switch (code) {
    'INSTALL_FAILED_OLDER_SDK' => 'This app needs a newer version of Android than the scooter has.',
    'INSTALL_FAILED_MISSING_SPLIT' => "Parts of this app aren't in the file. Choose the whole bundle (.apks, .apkm or .xapk).",
    'INSTALL_FAILED_NO_MATCHING_ABIS' => "This version isn't made for the scooter's processor. Look for an ARM version of the app.",
    'INSTALL_FAILED_INSUFFICIENT_STORAGE' => "The scooter doesn't have enough free space for this app.",
    'INSTALL_FAILED_UPDATE_INCOMPATIBLE' ||
    'INSTALL_FAILED_SHARED_USER_INCOMPATIBLE' ||
    'INSTALL_PARSE_FAILED_INCONSISTENT_CERTIFICATES' =>
      'A copy of this app from someone else is already on the scooter. Uninstall that one first.',
    'INSTALL_FAILED_VERSION_DOWNGRADE' when downgrade =>
      "The scooter won't go back to an older version of this app. Remove it under On your scooter in Apps first, then install the older one.",
    'INSTALL_FAILED_VERSION_DOWNGRADE' => 'The scooter has a newer version of this app, and Android won\'t swap it for an older one.',
    'INSTALL_FAILED_TEST_ONLY' => "This is a test build, which Android won't install this way.",
    'INSTALL_FAILED_INVALID_APK' => "The app file is damaged or incomplete.",
    _ when code.startsWith('INSTALL_PARSE_FAILED_') => 'The app file is damaged or incomplete.',
    _ => "Android didn't install it ($code).",
  };
}

/// The installer's `INSTALL_…` code in [raw], if it gave one.
String? installFailureCode(String raw) => RegExp(r'(INSTALL_[A-Z_]+)').firstMatch(raw)?.group(1);
