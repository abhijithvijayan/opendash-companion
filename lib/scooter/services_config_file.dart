import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;

import 'firmware_block.dart';

/// What each feature wants of Ola's `som_service_config.json`. They know
/// nothing of each other: [ConfigPlan] makes one edit of them all.
class ConfigWants {
  const ConfigWants({required this.block, required this.keepLte, required this.cutWrites});

  /// Ola's firmware updates blocked, and the file locked.
  final bool block;

  /// Mobile data kept on while riding; written only along with [block].
  final bool keepLte;

  /// Ola's ten snapshots a second off.
  final bool cutWrites;
}

/// The file and what is beside it, as one read of the head unit has them.
class ConfigRead {
  ConfigRead(List<String?> r, {this.kept})
      : data = r[0],
        vendor = r[1],
        canLock = r[2] != null || r[0] == null,
        locked = (r[2] ?? '').split(' ').first.contains('i'),
        saved = r[3] != null,
        absent = r[4] != null,
        current = r[0] == null ? null : ServicesConfig.parse(r[0]!),
        factory = r[1] == null ? null : ServicesConfig.parse(r[1]!);

  final String? data;
  final String? vendor;

  /// The original kept beside the file; read only where it may go back.
  final String? kept;

  /// No answer to lsattr at all: a head unit that cannot read the lock
  /// cannot set it either.
  final bool canLock;
  final bool locked;
  final bool saved;
  final bool absent;
  final ServicesConfig? current;
  final ServicesConfig? factory;

  bool get blocked => current?.blocked ?? false;

  /// What Ola's services read: the factory copy where there is no other.
  ServicesConfig? get inForce => data == null ? factory : current;
}

/// The text an edit starts from.
enum ConfigBase { inForce, factory, kept }

/// One edit: null leaves that part as the base has it.
class ConfigEdit {
  const ConfigEdit({this.block = false, this.lteTo, this.snapshotsTo});
  final bool block;
  final String? lteTo;
  final bool? snapshotsTo;

  bool shownBy(ServicesConfig? c) =>
      c != null && (!block || c.blocked) && (lteTo == null || c.lteFlag == lteTo) && (snapshotsTo == null || c.snapshots == snapshotsTo);
}

/// What there is to do to the file, decided from one read before anything is
/// sent. At most one of [edits] is put in force.
class ConfigPlan {
  const ConfigPlan._({required this.base, this.edits = const [], this.ours = false, this.olaWrote = false, this.tidy = false, this.unreadable = false});

  final ConfigBase base;

  /// Everything wanted first, then with less, so that a part that cannot be
  /// written never costs the others. Empty: no edit is needed.
  final List<ConfigEdit> edits;

  /// The file in force is the copy OpenDash made where there was none.
  final bool ours;

  /// It was, until Ola wrote its own over it: never removed.
  final bool olaWrote;

  /// The block's traces are to come off, with or without an edit.
  final bool tidy;

  /// Not a file OpenDash understands: left alone.
  final bool unreadable;

  bool get idle => edits.isEmpty && !tidy;

  static String sha(String text) => sha256.convert(utf8.encode(text)).toString();

  /// [copySha] is of the copy last made from the factory file without the
  /// block: a marked file that is neither that nor blocked is Ola's.
  static ConfigPlan of(ConfigRead r, ConfigWants w, {required String copySha, bool noLte = false, bool noSnapshots = false}) {
    final marked = r.absent && r.data != null;
    final olaWrote = marked && !r.locked && !r.blocked && sha(r.data!) != copySha;
    final ours = marked && !olaWrote;

    // Ola's own value goes back once the rider turns this off, unless the
    // factory copy itself has them off (then it was never OpenDash's).
    bool? snapshotsFor(ServicesConfig? c) => noSnapshots || c == null || !c.snapshotsEditable
        ? null
        : w.cutWrites
            ? (c.snapshots! ? false : null)
            : (!c.snapshots! && r.factory?.snapshots != false ? true : null);

    if (w.block) {
      final c = r.inForce;
      final base = r.data == null ? ConfigBase.factory : ConfigBase.inForce;
      if (c == null) return ConfigPlan._(base: base, unreadable: true);
      final String? lte = noLte || !c.lteEditable
          ? null
          : w.keepLte
              ? (c.lteFlag == ServicesConfig.lteOff ? null : ServicesConfig.lteOff)
              : (c.lteFlag == ServicesConfig.lteOff && r.factory?.lteFlag != ServicesConfig.lteOff ? ServicesConfig.lteStock : null);
      final snapshots = snapshotsFor(c);
      final need = !r.blocked;
      return ConfigPlan._(base: base, ours: ours, olaWrote: olaWrote, edits: [
        if (need || lte != null || snapshots != null) ConfigEdit(block: true, lteTo: lte, snapshotsTo: snapshots),
        if (snapshots != null && (need || lte != null)) ConfigEdit(block: true, lteTo: lte),
        if (lte != null && (need || snapshots != null)) ConfigEdit(block: true, snapshotsTo: snapshots),
        if (lte != null && snapshots != null && need) const ConfigEdit(block: true),
        if (need && snapshots != null) ConfigEdit(snapshotsTo: snapshots),
      ]);
    }

    // The kept original only over a blocked file: one that is not is already
    // back, or newer from Ola.
    if (r.saved && (r.data == null || r.current == null || r.blocked)) {
      final to = snapshotsFor(r.kept == null ? null : ServicesConfig.parse(r.kept!));
      return ConfigPlan._(base: ConfigBase.kept, tidy: true, edits: [if (to != null) ConfigEdit(snapshotsTo: to)]);
    }
    if (ours || r.data == null) {
      final to = w.cutWrites ? snapshotsFor(r.factory) : null;
      final block = r.locked || r.blocked;
      // Made from this factory file, or that cannot be read just now.
      final right = ours && !block && (r.vendor == null || (to != null && ServicesConfig.onlyBlocked(r.vendor!, r.data!, snapshotsTo: to, block: false)));
      if (right && w.cutWrites) return const ConfigPlan._(base: ConfigBase.factory, ours: true);
      return ConfigPlan._(base: ConfigBase.factory, ours: ours, tidy: ours || r.absent, edits: [if (to != null) ConfigEdit(snapshotsTo: to)]);
    }
    final to = snapshotsFor(r.current);
    return ConfigPlan._(
      base: ConfigBase.inForce,
      olaWrote: olaWrote,
      tidy: r.locked || r.saved || r.absent,
      edits: [if (to != null) ConfigEdit(snapshotsTo: to)],
    );
  }
}

enum ConfigOutcome {
  /// The file reads as the edit asked.
  written,

  /// No edit: the original back, or OpenDash's copy, lock or mark gone.
  restored,

  /// Nothing touched: Ola's update runs, or the scooter moves.
  held,

  /// Nothing touched: the file was written by another since it was read.
  changed,

  /// No edit could be made, or it did not read back.
  failed,
}

class ConfigResult {
  const ConfigResult(this.outcome, {this.edit, this.after, this.at});
  final ConfigOutcome outcome;

  /// The edit that was put in force.
  final ConfigEdit? edit;
  final ConfigRead? after;

  /// Where it failed: the edit's command, what it made, or the swap.
  final String? at;
}

/// The only writer of `som_service_config.json`. An edit is made on a copy,
/// read back against its base, and swapped in once, only if the file is
/// still the one that was read.
class ServicesConfigFile {
  const ServicesConfigFile(this.paths, {required this.run, required this.held, required this.madeCopy});
  final List<String> paths;
  final Future<List<String?>?> Function(List<String> commands, {required String name, bool stopOnFail}) run;

  /// Nothing may be written now.
  final bool Function() held;

  /// Told the hash of a copy about to be made from the factory file.
  final Future<void> Function(String sha) madeCopy;

  /// Null where the head unit did not answer.
  Future<ConfigRead?> read({bool kept = false}) async {
    final r = await run(FirmwareBlock.readCommands(paths), name: 'firmware_block_read', stopOnFail: false);
    if (r == null) return null;
    final text = kept && r[3] != null ? (await run([FirmwareBlock.readKeptCommand(paths)], name: 'firmware_block_kept', stopOnFail: false))?.first : null;
    return ConfigRead(r, kept: text);
  }

  Future<void> lock() => run([FirmwareBlock.lockCommand(paths)], name: 'firmware_block_lock', stopOnFail: false);
  Future<void> _unlock() => run([FirmwareBlock.unlockCommand(paths)], name: 'firmware_block_unlock', stopOnFail: false);
  Future<void> _drop() => run([FirmwareBlock.dropEditedCommand(paths)], name: 'firmware_block_drop', stopOnFail: false);

  Future<ConfigResult> apply(ConfigRead r, ConfigPlan plan) async {
    if (held()) return const ConfigResult(ConfigOutcome.held);
    final base = switch (plan.base) { ConfigBase.inForce => r.data, ConfigBase.factory => r.vendor, ConfigBase.kept => r.kept };
    String? at;
    for (final e in plan.edits) {
      final made = await run(FirmwareBlock.editCommands(paths, base: plan.base, edit: e), name: 'firmware_block_edit');
      final edited = made == null || made.contains(null) ? null : (await run([FirmwareBlock.readEditedCommand(paths)], name: 'firmware_block_edited'))?.first;
      if (edited != null && ServicesConfig.onlyBlocked(base!, edited, lteTo: e.lteTo, snapshotsTo: e.snapshotsTo, block: e.block)) {
        return _swap(r, plan, e, edited);
      }
      at ??= edited == null ? 'edit' : 'edited';
      await _drop();
    }
    if (plan.tidy) return _restore(r, plan);
    // beta.27 to beta.29 locked Ola's own values when their write failed.
    if (r.locked && !r.blocked && !held()) await _unlock();
    return ConfigResult(ConfigOutcome.failed, at: at);
  }

  /// The edit took a moment: a ride, an update or Ola's own write may have
  /// come in it.
  Future<ConfigOutcome?> _stop(ConfigRead r) async {
    final now = await run([FirmwareBlock.readCommands(paths).first], name: 'firmware_block_recheck', stopOnFail: false);
    if (held()) return ConfigOutcome.held;
    return now == null || now.first != r.data ? ConfigOutcome.changed : null;
  }

  Future<ConfigResult> _swap(ConfigRead r, ConfigPlan plan, ConfigEdit e, String edited) async {
    final stop = await _stop(r);
    if (stop != null) {
      await _drop();
      return ConfigResult(stop);
    }
    final keep = e.block && r.data != null && !r.saved && !plan.ours;
    final mark = r.data == null && !r.saved && !r.absent;
    // Before it is in force: a copy this does not name is taken for Ola's.
    if (plan.base == ConfigBase.factory && !e.block) await madeCopy(ConfigPlan.sha(edited));
    if (r.data != null && (e.block || r.locked)) await _unlock();
    await run(
      FirmwareBlock.swapCommands(paths, keep: keep, mark: mark, dropKept: !e.block && r.saved, dropMark: plan.olaWrote || (r.absent && plan.base == ConfigBase.kept)),
      name: 'firmware_block',
    );
    var after = await read();
    if (!e.shownBy(after?.current)) {
      await _drop();
      // Only what this swap put beside an unchanged file.
      if (after != null && after.data == r.data && (keep || mark)) {
        await run([FirmwareBlock.dropTraceCommand(paths, kept: keep)], name: 'firmware_block_drop', stopOnFail: false);
      }
    }
    // Locked only once it reads as blocked: a lock on Ola's own values
    // protects nothing and keeps the file from being put right.
    if (e.block && (after?.blocked ?? false)) {
      await lock();
      after = await read();
    }
    return e.shownBy(after?.current)
        ? ConfigResult(ConfigOutcome.written, edit: e, after: after)
        : ConfigResult(ConfigOutcome.failed, after: after, at: 'swap');
  }

  Future<ConfigResult> _restore(ConfigRead r, ConfigPlan plan) async {
    final stop = await _stop(r);
    if (stop != null) return ConfigResult(stop);
    if (r.locked) await _unlock();
    await run(
      plan.base == ConfigBase.kept || plan.ours
          ? FirmwareBlock.releaseCommands(paths, saved: plan.base == ConfigBase.kept, absent: plan.ours)
          : [if (r.saved) FirmwareBlock.dropTraceCommand(paths, kept: true), if (r.absent) FirmwareBlock.dropTraceCommand(paths, kept: false)],
      name: 'firmware_block_release',
    );
    final after = await read();
    final ok = after != null && !after.locked && !after.saved && !(after.absent && plan.ours);
    return ConfigResult(ok ? ConfigOutcome.restored : ConfigOutcome.failed, after: after, at: ok ? null : 'restore');
  }
}
