import 'dart:convert';

/// One reading of `som_service_config.json`: the two charge thresholds Ola's
/// updater (HOTA) holds every download and install it starts by itself to.
class ServicesConfig {
  const ServicesConfig({required this.download, required this.install});
  final int download;
  final int install;

  /// No charge reaches 101: HOTA never downloads or installs by itself,
  /// and the phone app's start commands are held to the same check.
  static const blockedAt = 101;

  bool get blocked => download >= blockedAt && install >= blockedAt;

  static final _download = RegExp(r'("ota_download_threshold_soc"\s*:\s*)"?(\d+)"?');
  static final _install = RegExp(r'("ota_install_threshold_soc"\s*:\s*)"?(\d+)"?');

  /// The file as HOTA reads it (`SomConfigData`: `config-name` must be
  /// "ola-service", the thresholds in `otam`), or null for anything else:
  /// a file OpenDash does not understand is left alone.
  static ServicesConfig? parse(String text) {
    try {
      final doc = jsonDecode(text);
      if (doc is! Map || doc['config-name'] != 'ola-service') return null;
      final otam = doc['otam'];
      if (otam is! Map) return null;
      int? n(Object? v) => v is int ? v : v is String ? int.tryParse(v) : null;
      final d = n(otam['ota_download_threshold_soc']), i = n(otam['ota_install_threshold_soc']);
      if (d == null || i == null) return null;
      // Each key once: the edit below changes the one HOTA reads.
      if (_download.allMatches(text).length != 1 || _install.allMatches(text).length != 1) return null;
      return ServicesConfig(download: d, install: i);
    } catch (_) {
      return null;
    }
  }

  /// [text] with the two thresholds at [blockedAt] and every other byte as
  /// it was: other services read the same file (watchdog timings, the
  /// nightly restart, the support number). Null when [text] is not one
  /// [parse] reads.
  static String? blockedText(String text) {
    if (parse(text) == null) return null;
    return text
        .replaceFirstMapped(_download, (m) => '${m[1]}$blockedAt')
        .replaceFirstMapped(_install, (m) => '${m[1]}$blockedAt');
  }
}

/// The commands that put the block on and take it off, through the head
/// unit's diagnostics service (`RecoveryService`), which runs each split at
/// spaces with no shell. Only the profiles' own paths, and the file's
/// content only as base64. Which to send, and when, is the notifier's
/// (`lib/state/firmware_block_state.dart`).
class FirmwareBlock {
  static const _known = {
    '/data/ola/config/som_service_config.json',
    '/data/vendor/ola/config/som_service_config.json',
  };

  static const _knownVendor = {
    '/vendor/etc/config/som_service_config.json',
    '/vendor/etc/ola/config/som_service_config.json',
  };

  static String _data(List<String> paths) {
    final data = paths.isEmpty ? '' : paths.first;
    if (!_known.contains(data) || paths.length != 2 || !_knownVendor.contains(paths[1])) {
      throw ArgumentError.value(paths, 'paths', 'not a services config path');
    }
    return data;
  }

  static String saved(String data) => '$data.opendash-stock';
  static String absent(String data) => '$data.opendash-absent';

  /// Takes the lock off ([lockCommand]'s). `toybox` by name: Android 10
  /// has the command in toybox but no `chattr` link (the api29 emulator,
  /// 2026-12-15). Sent apart from the edit, and its failure tolerated: a
  /// head unit that cannot lock still gets the block.
  static String unlockCommand(List<String> paths) => 'toybox chattr -i ${_data(paths)}';

  /// Locks the copy (`chattr +i`): HOTA's own rewrite from a cloud config
  /// command then fails, caught and logged by HOTA
  /// (`ConfigUpdateController.writeConfigsToFile`), and the block holds.
  static String lockCommand(List<String> paths) => 'toybox chattr +i ${_data(paths)}';

  /// The edit, sent unlocked ([unlockCommand] first) and stopped at the
  /// first failure: keeps the original beside it once (or marks that there
  /// was none, the Gen 3 default), writes [blocked] next to it and swaps it
  /// in. [lockCommand] after.
  static List<String> blockCommands(List<String> paths, {required bool dataExists, required bool saved, required String blocked}) {
    final data = _data(paths);
    final dir = data.substring(0, data.lastIndexOf('/'));
    final b64 = base64.encode(utf8.encode(blocked));
    return [
      if (!dataExists) 'mkdir -p $dir',
      // -n: never over a kept original, whatever [saved] says (a blocked
      // copy once overwrote it on the emulator when told it was not kept).
      if (dataExists && !saved) 'cp -np $data ${FirmwareBlock.saved(data)}',
      if (!dataExists && !saved) 'touch ${absent(data)}',
      'sh -c echo\${IFS}$b64|base64\${IFS}-d>$data.opendash-new',
      // HOTA itself leaves the file world-readable (chmod 777).
      'chmod 777 $data.opendash-new',
      'mv $data.opendash-new $data',
    ];
  }

  /// After [unlockCommand]: puts the original back ([saved]), or removes the
  /// copy OpenDash made where there was none ([absent]): HOTA reads the
  /// /vendor copy again. With neither there is nothing to put back: a file
  /// OpenDash did not make is never deleted (on a Gen 1 it is Ola's own).
  static List<String> releaseCommands(List<String> paths, {required bool saved, required bool absent}) {
    final data = _data(paths);
    return [
      if (saved) 'mv ${FirmwareBlock.saved(data)} $data',
      if (!saved && absent) 'rm $data',
      if (!saved && absent) 'rm ${FirmwareBlock.absent(data)}',
    ];
  }

  /// Read-only: the copy in force, the factory copy, the lock, and what was
  /// kept. Each answers on its own; a missing file is a failed command.
  static List<String> readCommands(List<String> paths) {
    final data = _data(paths);
    return [
      'cat $data',
      'cat ${paths[1]}',
      'toybox lsattr $data',
      'ls ${saved(data)}',
      'ls ${absent(data)}',
    ];
  }
}
