String explainInstallFailure(String raw) {
  final code = RegExp(r'(INSTALL_[A-Z_]+)').firstMatch(raw)?.group(1);
  if (code == null) {
    final first = raw.split('\n').first.trim();
    return 'Install failed: $first';
  }
  if (code == 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') return 'A build signed by a different key is installed. Uninstall it first.';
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
