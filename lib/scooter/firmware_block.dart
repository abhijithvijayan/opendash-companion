import 'dart:convert';

import 'services_config_file.dart' show ConfigBase, ConfigEdit;

/// One reading of `som_service_config.json`: the two charge thresholds Ola's
/// updater (HOTA) holds every download and install it starts by itself to,
/// and the connectivity service's drive-mode switch-off (`drive_lte.dart`),
/// which lives in the same file and is written in the same edit.
class ServicesConfig {
  const ServicesConfig({required this.download, required this.install, this.lteFlag, this.lteEditable = false, this.snapshots, this.snapshotsEditable = false});
  final int download;
  final int install;

  /// `connectivity_service.Drive_Mode_LTE_Disable` as the file has it, or
  /// null where it has none.
  final String? lteFlag;

  /// The key is there once, as a string: the edit can set it, and changes
  /// the one the service reads.
  final bool lteEditable;

  /// `data_aggregator.enable_hf_data_packet` as the file has it, null where
  /// it has none. On, Ola's data aggregator takes ten snapshots a second in
  /// every state, locked included, and syncs a packet counter to the eMMC
  /// for each (`HfePublisher.constructHFPacket`, 4.6.3, 5.0.0 and 7.1.8
  /// alike). They are only for the recording around a fault that it sends
  /// Ola. Read once, when that service starts.
  final bool? snapshots;

  /// The key is there once, as a plain true or false.
  final bool snapshotsEditable;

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
  static final _snapshots = RegExp(r'"enable_hf_data_packet"\s*:\s*(true|false)\b');
  static final _snapshotsKey = RegExp(r'"enable_hf_data_packet"');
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
      final a = doc['data_aggregator'];
      final snapshots = a is Map ? a['enable_hf_data_packet'] : null;
      return ServicesConfig(
        download: d,
        install: i,
        lteFlag: flag is String ? flag : null,
        lteEditable: flag is String && _lte.allMatches(text).length == 1,
        snapshots: snapshots is bool ? snapshots : null,
        snapshotsEditable: snapshots is bool && _snapshots.allMatches(text).length == 1 && _snapshotsKey.allMatches(text).length == 1,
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
  /// put it back), and may differ; with [snapshotsTo] so may the snapshots
  /// switch, which must then read that. Without [block] (the rider has the
  /// block off) the thresholds must be as they were.
  static bool onlyBlocked(String original, String edited, {String? lteTo, bool? snapshotsTo, bool block = true}) {
    final after = parse(edited);
    if (parse(original) == null || after == null || (block && !after.blocked)) return false;
    final lte = lteTo != null;
    if (lte && (after.lteFlag != lteTo || (lteTo != lteOff && lteTo != lteStock))) return false;
    if (snapshotsTo != null && after.snapshots != snapshotsTo) return false;
    String levelled(String text) {
      final doc = jsonDecode(text) as Map;
      if (block) {
        (doc['otam'] as Map)
          ..['ota_download_threshold_soc'] = blockedAt
          ..['ota_install_threshold_soc'] = blockedAt;
      }
      if (lte) (doc['connectivity_service'] as Map)['Drive_Mode_LTE_Disable'] = lteTo;
      final aggregator = doc['data_aggregator'];
      if (snapshotsTo != null && aggregator is Map) aggregator['enable_hf_data_packet'] = snapshotsTo;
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

  /// The data aggregator, which reads the snapshots switch only as it
  /// starts: stopped once so that it does. Android starts it again by itself
  /// (the state manager binds it with auto-create on every generation), it is
  /// on no watchdog's list, and the services that send it data catch a dead
  /// listener. [startAggregator] only if it did not come back.
  static const aggregator = 'com.olaelectric.dataaggregator';
  static const aggregatorPid = 'pidof $aggregator';
  static const startAggregator = 'am startservice -n $aggregator/$aggregator.services.DataAggregatorService';

  static String stopAggregator(int pid) {
    if (pid < 2) throw ArgumentError.value(pid, 'pid');
    return 'kill $pid';
  }

  static String _snapshotsSet(bool to) => 's/("enable_hf_data_packet"[^a-z]*)${!to}/\\1$to/';

  /// The edited copy, made beside the file and not yet in force: [base]
  /// with only [edit] changed. Stopped at the first failure.
  /// [readEditedCommand] then, and [swapCommands] only when it reads as
  /// [ServicesConfig.onlyBlocked].
  static List<String> editCommands(List<String> paths, {required ConfigBase base, required ConfigEdit edit}) {
    final data = _data(paths);
    final sets = [
      if (edit.block) ...[_raise('ota_download_threshold_soc'), _raise('ota_install_threshold_soc')],
      if (edit.lteTo != null) _lteSet(edit.lteTo!),
      if (edit.snapshotsTo != null) _snapshotsSet(edit.snapshotsTo!),
    ];
    if (sets.isEmpty) throw ArgumentError.value(edit, 'edit', 'changes nothing');
    return [
      if (base == ConfigBase.factory) 'mkdir -p ${data.substring(0, data.lastIndexOf('/'))}',
      'cp ${switch (base) { ConfigBase.inForce => data, ConfigBase.factory => paths[1], ConfigBase.kept => saved(data) }} ${edited(data)}',
      'toybox sed -i -E ${sets.map((s) => '-e $s').join(' ')} ${edited(data)}',
    ];
  }

  static String readEditedCommand(List<String> paths) => 'cat ${edited(_data(paths))}';

  /// Puts the edited copy in force, unlocked ([unlockCommand] first);
  /// [lockCommand] after. Stopped at the first failure: with [keep] the file
  /// is only replaced once its original is kept, with [mark] once it is
  /// marked that there was none (the Gen 3 default).
  static List<String> swapCommands(List<String> paths, {bool keep = false, bool mark = false, bool dropKept = false, bool dropMark = false}) {
    final data = _data(paths);
    return [
      // -n: never over a kept original (a blocked copy once overwrote it on
      // the emulator when told it was not kept).
      if (keep) 'cp -np $data ${saved(data)}',
      if (mark) 'touch ${absent(data)}',
      // HOTA itself leaves the file world-readable (chmod 777).
      'chmod 777 ${edited(data)}',
      'mv ${edited(data)} $data',
      if (dropKept) dropTraceCommand(paths, kept: true),
      if (dropMark) dropTraceCommand(paths, kept: false),
    ];
  }

  /// The kept original, or the mark that there was none, no longer needed.
  static String dropTraceCommand(List<String> paths, {required bool kept}) => 'rm -f ${kept ? saved(_data(paths)) : absent(_data(paths))}';

  static String readKeptCommand(List<String> paths) => 'cat ${saved(_data(paths))}';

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
