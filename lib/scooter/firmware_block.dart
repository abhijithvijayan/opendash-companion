import 'dart:convert';

/// One reading of `som_service_config.json`: the two charge thresholds Ola's
/// updater (HOTA) holds every download and install it starts by itself to,
/// and the connectivity service's drive-mode switch-off (`drive_lte.dart`),
/// which lives in the same file and is written in the same edit.
class ServicesConfig {
  const ServicesConfig({required this.download, required this.install, this.lteFlag, this.lteEditable = false});
  final int download;
  final int install;

  /// `connectivity_service.Drive_Mode_LTE_Disable` as the file has it, or
  /// null where it has none.
  final String? lteFlag;

  /// The key is there once, as a string: the edit can set it, and changes
  /// the one the service reads.
  final bool lteEditable;

  /// What the edit sets it to: a low-voltage dip then never latches the
  /// switch-off (`VehicleParserManager` keeps "FEATURE_OFF" as it is).
  static const lteOff = 'FEATURE_OFF';

  /// Ola's own value, put back when the rider turns that off: the next dip
  /// latches the switch-off again, as stock.
  static const lteStock = 'FALSE';

  /// Nothing left to write for mobile data: set, or not there to set.
  bool get lteHeld => !lteEditable || lteFlag == lteOff;

  /// No charge reaches 101: HOTA never downloads or installs by itself,
  /// and the phone app's start commands are held to the same check.
  static const blockedAt = 101;

  bool get blocked => download >= blockedAt && install >= blockedAt;

  static final _download = RegExp(r'("ota_download_threshold_soc"\s*:\s*)"?(\d+)"?');
  static final _install = RegExp(r'("ota_install_threshold_soc"\s*:\s*)"?(\d+)"?');
  static final _lte = RegExp(r'"Drive_Mode_LTE_Disable"\s*:\s*"[^"]*"');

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
      final c = doc['connectivity_service'];
      final flag = c is Map ? c['Drive_Mode_LTE_Disable'] : null;
      return ServicesConfig(
        download: d,
        install: i,
        lteFlag: flag is String ? flag : null,
        lteEditable: flag is String && _lte.allMatches(text).length == 1,
      );
    } catch (_) {
      return null;
    }
  }

  /// Whether [edited] is [original] with the two thresholds at [blockedAt]
  /// and nothing else changed: other services read the same file (watchdog
  /// timings, the nightly restart, the support number). What the head unit
  /// wrote is held to this before it replaces Ola's copy. With [lteTo] the
  /// drive-mode switch-off must read that too ([lteOff], or [lteStock] to
  /// put it back), and is the one other thing that may differ.
  static bool onlyBlocked(String original, String edited, {String? lteTo}) {
    final after = parse(edited);
    if (parse(original) == null || !(after?.blocked ?? false)) return false;
    final lte = lteTo != null;
    if (lte && (after!.lteFlag != lteTo || (lteTo != lteOff && lteTo != lteStock))) return false;
    String levelled(String text) {
      final doc = jsonDecode(text) as Map;
      (doc['otam'] as Map)
        ..['ota_download_threshold_soc'] = blockedAt
        ..['ota_install_threshold_soc'] = blockedAt;
      if (lte) (doc['connectivity_service'] as Map)['Drive_Mode_LTE_Disable'] = lteTo;
      return jsonEncode(doc);
    }

    return levelled(original) == levelled(edited);
  }
}

/// The commands that put the block on and take it off, through the head
/// unit's diagnostics service (`RecoveryService`), which runs each split at
/// spaces with no shell. Only the profiles' own paths, and only file tools:
/// a shell writing the file (`sh -c ...>file`) failed on every scooter that
/// tried, Gen 1 to 3, while `cp` beside it worked (Gen 3 log, 2026-12-16).
/// Which to send, and when, is the notifier's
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

  static String edited(String data) => '$data.opendash-new';

  /// One threshold to 101, whatever it was; a quoted number keeps its quotes.
  static String _raise(String key) => 's/("$key"[^0-9]*)[0-9]+/\\1${ServicesConfig.blockedAt}/';

  /// The drive-mode switch-off to [to], whatever it was. No space in it:
  /// the diagnostics service splits a command at spaces.
  static String _lteSet(String to) {
    if (to != ServicesConfig.lteOff && to != ServicesConfig.lteStock) throw ArgumentError.value(to, 'to');
    return 's/("Drive_Mode_LTE_Disable"[^"]*")[^"]*/\\1$to/';
  }

  /// The edited copy, made beside the file and not yet in force: keeps the
  /// original once (or marks that there was none, the Gen 3 default), copies
  /// the file in force and raises the two thresholds in the copy, and with
  /// [lteTo] sets the drive-mode switch-off in it too. Stopped at the first
  /// failure. [readEditedCommand] then, and [swapCommands] only when it
  /// reads as [ServicesConfig.onlyBlocked].
  static List<String> editCommands(List<String> paths, {required bool dataExists, required bool saved, String? lteTo}) {
    final data = _data(paths);
    final dir = data.substring(0, data.lastIndexOf('/'));
    return [
      if (!dataExists) 'mkdir -p $dir',
      // -n: never over a kept original, whatever [saved] says (a blocked
      // copy once overwrote it on the emulator when told it was not kept).
      if (dataExists && !saved) 'cp -np $data ${FirmwareBlock.saved(data)}',
      if (!dataExists && !saved) 'touch ${absent(data)}',
      'cp ${dataExists ? data : paths[1]} ${edited(data)}',
      'toybox sed -i -E -e ${_raise('ota_download_threshold_soc')} -e ${_raise('ota_install_threshold_soc')}${lteTo == null ? '' : ' -e ${_lteSet(lteTo)}'} ${edited(data)}',
    ];
  }

  static String readEditedCommand(List<String> paths) => 'cat ${edited(_data(paths))}';

  /// Puts the edited copy in force, unlocked ([unlockCommand] first);
  /// [lockCommand] after.
  static List<String> swapCommands(List<String> paths) {
    final data = _data(paths);
    return [
      // HOTA itself leaves the file world-readable (chmod 777).
      'chmod 777 ${edited(data)}',
      'mv ${edited(data)} $data',
    ];
  }

  /// An edited copy that is not used is not left behind.
  static String dropEditedCommand(List<String> paths) => 'rm -f ${edited(_data(paths))}';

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
