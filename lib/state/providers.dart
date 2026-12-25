import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../adb/adb.dart';
import '../adb/adb_api.g.dart';
import '../discovery/identity.dart';
import '../discovery/scan.dart' show findByMac;
import '../flows.dart';
import '../releases/background.dart' show dropSuperseded, heldBuild;
import '../releases/notifications.dart' show clearUpdateNotifications;
import '../releases/notify.dart';
import '../releases/release.dart';
import '../scooter/channel_handoff.dart';
import '../scooter/diagnostics.dart';
import '../scooter/firmware_block_status.dart';
import '../scooter/operations.dart';
import 'notices.dart';
import '../report/app_log.dart';
import '../scooter/ids.dart';
import 'prefs.dart';

export '../scooter/ids.dart'
    show kOpenDashRepo, kCompanionRepo, kCompanionBuild, kCompanionVersion;

const kCompanionCertSha256 = String.fromEnvironment('COMPANION_CERT_SHA256');

final prefsProvider = Provider<Prefs>(
  (ref) => throw UnimplementedError('overridden in main'),
);
final adbProvider = Provider<Adb>((ref) => PigeonAdb());
final inspectProvider = Provider<Inspect>((ref) => AdbHostApi().inspectApk);

/// The scoped link-local host of the scooter with a MAC, or null.
final macLookupProvider = Provider<Future<String?> Function(String mac)>((ref) => findByMac);

/// The app's cache, which the installer's FileProvider shares from.
final downloadDirProvider = Provider<Directory>(
  (ref) => Directory('${Directory.systemTemp.path}/downloads'),
);
final reportsDirProvider = Provider<Directory>(
  (ref) => Directory('${Directory.systemTemp.path}/reports'),
);

/// Overridden in main with one in the app's files directory.
final appLogProvider = Provider<AppLog>(
  (ref) => AppLog(File('${Directory.systemTemp.path}/logs/companion.log')),
);

/// The pause between two tries at a scooter that isn't answering yet.
/// Takes an update's notifications out of the shade.
final clearUpdateNoteProvider = Provider<Future<void> Function(UpdateNote)>(
  (_) => clearUpdateNotifications,
);

final pauseProvider = Provider<Future<void> Function(Duration)>(
  (ref) =>
      (d) => Future<void>.delayed(d),
);

final httpProvider = Provider<http.Client>((ref) {
  final c = http.Client();
  ref.onDispose(c.close);
  return c;
});

/// What a rider types, as the host to dial: `adb connect` taught them to add
/// `:5555`, and IPv6 comes bracketed when it carries a port.
String normalizeHost(String raw) {
  var h = raw.trim();
  final bracketed = RegExp(r'^\[(.+)\](?::\d+)?$').firstMatch(h);
  if (bracketed != null) return bracketed.group(1)!;
  if (':'.allMatches(h).length == 1) h = h.substring(0, h.indexOf(':'));
  return h;
}

class AckNotifier extends Notifier<bool> {
  @override
  bool build() => ref.read(prefsProvider).ackAccepted;

  Future<void> accept() async {
    await ref.read(prefsProvider).acceptAck();
    state = true;
  }
}

final ackProvider = NotifierProvider<AckNotifier, bool>(AckNotifier.new);

class RecentsNotifier extends Notifier<List<Recent>> {
  @override
  List<Recent> build() => ref.read(prefsProvider).recents;

  Future<void> remember(String host, {String? mac, int? build}) async {
    // Collapse onto the same scooter: by identity (MAC) when known, else by a
    // shared address. One physical scooter stays one entry across its addresses.
    final old = state
        .where(
          (r) =>
              (mac != null && r.mac == mac) ||
              r.host == host ||
              r.addresses.contains(host),
        )
        .firstOrNull;
    final addresses = <String>{...?old?.addresses, host}.toList();
    final display = addresses.firstWhere(
      (a) => !a.contains(':'),
      orElse: () => addresses.first,
    );
    final merged = Recent(
      display,
      mac: mac ?? old?.mac,
      addresses: addresses,
      build: build ?? old?.build,
      seen: DateTime.now().millisecondsSinceEpoch,
    );
    final next = [merged, ...state.where((r) => r != old)].take(5).toList();
    state = next;
    await ref.read(prefsProvider).setRecents(next);
  }

  Future<void> forget(String host) async {
    state = state
        .where((r) => r.host != host && !r.addresses.contains(host))
        .toList();
    await ref.read(prefsProvider).setRecents(state);
  }
}

final recentsProvider = NotifierProvider<RecentsNotifier, List<Recent>>(
  RecentsNotifier.new,
);

class ConnectionState {
  const ConnectionState({
    this.host,
    this.outcome,
    this.status,
    this.busy = false,
    this.error,
    this.provision,
    this.note,
  });
  final String? host;
  final ConnectOutcome? outcome;
  final ScooterStatus? status;
  final bool busy;
  final String? error;

  /// What the app is doing about the scooter while [busy], when it is more
  /// than connecting.
  final String? note;

  /// Result of auto-provisioning the adb key; null when it wasn't attempted.
  final ProvisionOutcome? provision;

  bool get connected => outcome == ConnectOutcome.ok;
}

/// What connecting is doing now, in the order it is done.
enum ConnectStep {
  finding('Finding the scooter'),
  signingIn('Signing in'),

  /// Only when the scooter doesn't know this phone's key.
  access('Setting up access'),
  reading('Reading OpenDash'),
  apps('Reading the apps');

  const ConnectStep(this.label);
  final String label;
}

/// The step connecting is on; [done] of [total] apps on [ConnectStep.apps].
/// [setUp]: access was set up on the way.
typedef ConnectProgress = ({ConnectStep step, int done, int total, bool setUp});

class ConnectProgressNotifier extends Notifier<ConnectProgress?> {
  @override
  ConnectProgress? build() => null;

  final _clock = Stopwatch();
  final _took = <String>[];

  /// Starts at the first step.
  void begin() {
    _took.clear();
    _clock
      ..reset()
      ..start();
    state = (step: ConnectStep.finding, done: 0, total: 0, setUp: false);
  }

  void to(ConnectStep step, {int done = 0, int total = 0}) {
    final now = state;
    if (now == null) return;
    if (now.step != step) _lap(now.step);
    state = (step: step, done: done, total: total, setUp: now.setUp || step == ConnectStep.access);
  }

  void _lap(ConnectStep step) {
    _took.add('${step.name} ${seconds(_clock.elapsed)}');
    _clock.reset();
  }

  /// How long each step took, for the app's log; null when none was begun.
  String? end() {
    final now = state;
    if (now == null) return null;
    _lap(now.step);
    _clock.stop();
    state = null;
    return _took.join(', ');
  }
}

final connectProgressProvider = NotifierProvider<ConnectProgressNotifier, ConnectProgress?>(ConnectProgressNotifier.new);

/// How many of the scooter's apps have had their signer read, while that
/// goes on behind the connected screen; null when nothing is being read.
class AppCheckNotifier extends Notifier<({int done, int total})?> {
  @override
  ({int done, int total})? build() => null;

  void show(int done, int total) => state = (done: done, total: total);
  void clear() => state = null;
}

final appCheckProvider = NotifierProvider<AppCheckNotifier, ({int done, int total})?>(AppCheckNotifier.new);

class ConnectionNotifier extends Notifier<ConnectionState> {
  @override
  ConnectionState build() => const ConnectionState();

  /// Goes up with every connect and disconnect. Work begun under an earlier
  /// one still ends in its own time, and must change nothing then: a connect
  /// the rider cancelled used to come back by itself.
  int _dialled = 0;

  /// The same for reading the apps' signers ([_checkApps]).
  int _check = 0;

  /// A status whose apps are still to be checked.
  StatusRead? _unchecked;

  Adb get _adb => ref.read(adbProvider);

  /// Identity of the scooter being connected (its MAC), threaded from
  /// discovery/recents so remembering and prior-mode survive the address change.
  String? _mac;

  /// Device key for storage: the MAC when known, else the dialed host. Uninstall
  /// reads the prior mode under this same key.
  String? deviceKey(String? host) => _mac ?? host;

  /// Seconds between tries while the scooter is on the network but not
  /// answering adb, and after its adbd was told to restart. Bounded: about a
  /// quarter and half a minute.
  static const _whileBusy = [2, 3, 5, 5];
  static const _afterProvision = [1, 2, 3, 4, 5, 5, 5, 5];

  /// How long an install waits for a scooter that restarted under it.
  static const _comeBackFor = Duration(minutes: 5);
  static const _comeBackEvery = Duration(seconds: 5);

  // Not "the scooter restarted": the scooter forgets the key for other
  // reasons too, and a rider was told so at every connect on a scooter
  // that had not restarted (2026-12-03).
  static const _settingUpAgain = 'Setting up access to the scooter again…';
  static const _settingUp = 'Setting up access to the scooter…';

  /// What the log calls the scooter: never its address, which is a link-local
  /// IPv6 made from its Wi-Fi MAC, or a place on the rider's network.
  String _label = 'scooter';

  /// [manual]: an address the rider typed.
  Future<void> connect(
    String host, {
    String? mac,
    bool manual = false,
    bool skipProvision = false,
  }) async {
    final mine = ++_dialled;
    bool gone() => mine != _dialled || !ref.mounted;
    holdAppCheck();
    _unchecked = null;
    final progress = ref.read(connectProgressProvider.notifier)..begin();
    final typedMac = parseMac(host);
    if (typedMac != null) {
      state = ConnectionState(host: host.trim(), busy: true, note: 'Looking for the scooter with this MAC address…');
      final found = await ref.read(macLookupProvider)(typedMac);
      if (gone()) return;
      if (found == null) {
        progress.end();
        _log('connect by MAC: nothing answered');
        state = ConnectionState(
          host: host.trim(),
          outcome: ConnectOutcome.unreachable,
          error: "Nothing with this MAC address answered. Check it against the phone hotspot's list of connected devices.",
        );
        return;
      }
      _log('connect by MAC: found on ${found.split('%').last}');
      host = found;
      mac = typedMac;
      manual = true;
    }
    host = normalizeHost(host);
    _label = manual
        ? 'manual address'
        : (host.contains(':') ? 'scooter (IPv6)' : 'scooter');
    _mac = mac ?? macFromLinkLocal(host);
    state = ConnectionState(host: host, busy: true);
    _adb.onSigningIn = () {
      if (!gone() && ref.read(connectProgressProvider)?.step == ConnectStep.finding) progress.to(ConnectStep.signingIn);
    };
    try {
      // A scooter this phone has been on accepted its key then: asking again
      // means it restarted and lost it.
      final known = ref
          .read(recentsProvider)
          .any(
            (r) =>
                r.host == host ||
                r.addresses.contains(host) ||
                (_mac != null && r.mac == _mac),
          );
      final r = await _reach(
        host,
        busyWaits: _whileBusy,
        allowProvision: !skipProvision,
        stop: gone,
        onProvision: () {
          if (gone()) return;
          progress.to(ConnectStep.access);
          state = ConnectionState(
            host: host,
            busy: true,
            note: known ? _settingUpAgain : _settingUp,
          );
        },
      );
      if (gone()) return;
      if (r.outcome == ConnectOutcome.ok) {
        progress.to(ConnectStep.reading);
        state = ConnectionState(
          host: host,
          outcome: ConnectOutcome.ok,
          busy: true,
        );
        await refresh();
      } else if (r.provision == ProvisionOutcome.ok) {
        // Access was set up, so this scooter is not sealed: its adbd is
        // restarting, or the whole scooter is.
        state = ConnectionState(
          host: host,
          outcome: ConnectOutcome.busy,
          provision: r.provision,
          error: "Access is set up, but the scooter isn't answering this phone yet. Give it a moment, then try again.",
        );
      } else if (r.outcome == ConnectOutcome.busy) {
        state = ConnectionState(
          host: host,
          outcome: ConnectOutcome.busy,
          error: "The scooter is on the network but isn't answering yet. It may still be starting; try again in a moment.",
        );
      } else {
        state = ConnectionState(
          host: host,
          outcome: r.outcome,
          provision: r.provision,
        );
      }
    } catch (e) {
      if (gone()) return;
      _log('connect $_label failed: ${e.runtimeType}: ${maskAddresses('$e')}');
      state = ConnectionState(
        host: host,
        outcome: ConnectOutcome.unreachable,
        error: '$e',
      );
    } finally {
      if (!gone()) {
        _adb.onSigningIn = null;
        if (progress.end() case final took?) _log('connect steps: $took');
      }
    }
  }

  /// Connects, and sets up access when adbd refuses this phone's key. Only a
  /// refusal does that: setting up restarts adbd, which a scooter that is
  /// merely slow to answer doesn't need and other adb tools pay for.
  Future<({ConnectOutcome outcome, ProvisionOutcome? provision})> _reach(
    String host, {
    required List<int> busyWaits,
    bool allowProvision = true,
    bool Function()? stop,
    void Function()? onProvision,
  }) async {
    var outcome = await _dial(
      host,
      'connect',
      busyWaits,
      (o) => o == ConnectOutcome.busy,
      stop,
    );
    if (outcome != ConnectOutcome.unauthorized || (stop?.call() ?? false)) {
      return (outcome: outcome, provision: null);
    }
    if (!allowProvision) {
      return (outcome: await _asked(host, outcome, stop), provision: null);
    }
    onProvision?.call();
    final (prov, detail) = await _adb.provision(host);
    _log(
      'provision $_label: ${prov.name}${prov == ProvisionOutcome.ok || detail == null ? '' : ' (${maskAddresses(detail)})'}',
    );
    if (prov != ProvisionOutcome.ok) {
      return (outcome: await _asked(host, outcome, stop), provision: prov);
    }
    if (detail != null && detail.isNotEmpty && detail != 'mfg') {
      await ref.read(prefsProvider).setPriorScooterMode(_mac ?? host, detail);
    }
    // adbd may be restarting: one try right away says nothing about it.
    outcome = await _dial(
      host,
      'reconnect',
      _afterProvision,
      (_) => true,
      stop,
    );
    return (outcome: outcome, provision: prov);
  }

  /// A scooter that refused the key and wasn't set up can still ask its rider
  /// itself: it is made to, and dialled again when they allowed this phone.
  Future<ConnectOutcome> _asked(String host, ConnectOutcome refused, bool Function()? stop) async {
    if (stop?.call() ?? false) return refused;
    if (!await _adb.askToAllow(host) || (stop?.call() ?? false)) return refused;
    return _dial(host, 'reconnect', const [], (_) => false, stop);
  }

  /// Tries again after each of [waits] while [retry] says the outcome may
  /// still change.
  Future<ConnectOutcome> _dial(
    String host,
    String what,
    List<int> waits,
    bool Function(ConnectOutcome) retry,
    bool Function()? stop,
  ) async {
    Future<ConnectOutcome> attempt() async {
      final outcome = await _adb.connect(host);
      final detail = _adb.connectDetail;
      _log(
        '$what $_label: ${outcome.name}${detail == null ? '' : ' (${maskAddresses(detail)})'}',
      );
      return outcome;
    }

    var outcome = await attempt();
    for (final seconds in waits) {
      if (outcome == ConnectOutcome.ok ||
          !retry(outcome) ||
          (stop?.call() ?? false)) {
        break;
      }
      await ref.read(pauseProvider)(Duration(seconds: seconds));
      if (stop?.call() ?? false) break;
      outcome = await attempt();
    }
    return outcome;
  }

  /// Waits for a scooter that stopped answering under a running operation to
  /// accept this phone again (a restart loses the key, so access is set up
  /// again when it asks). False when it isn't back in [_comeBackFor], can't
  /// be set up, or [stop] says to give up. Leaves [state] alone: the
  /// operation refreshes it when it ends.
  Future<bool> comeBack(bool Function() stop) async {
    final host = state.host;
    if (host == null) return false;
    _log('waiting for $_label to come back');
    final clock = Stopwatch()..start();
    final tries = _comeBackFor.inSeconds ~/ _comeBackEvery.inSeconds;
    for (var i = 0; i < tries && clock.elapsed < _comeBackFor; i++) {
      if (stop()) return false;
      if (i > 0) await ref.read(pauseProvider)(_comeBackEvery);
      try {
        final r = await _reach(host, busyWaits: const [], stop: stop);
        if (r.outcome == ConnectOutcome.ok) {
          _log('$_label is back after ${clock.elapsed.inSeconds} s');
          return true;
        }
        if (r.provision == ProvisionOutcome.unimplemented ||
            r.provision == ProvisionOutcome.failed) {
          break;
        }
      } catch (e) {
        _log(
          'reconnect $_label failed: ${e.runtimeType}: ${maskAddresses('$e')}',
        );
      }
    }
    _log('$_label did not come back (${clock.elapsed.inSeconds} s)');
    return false;
  }

  Future<void> refresh() async {
    final host = state.host;
    if (host == null || !state.connected) return;
    final mine = _dialled;
    bool gone() => mine != _dialled || !ref.mounted;
    holdAppCheck();
    _unchecked = null;
    state = ConnectionState(
      host: host,
      outcome: state.outcome,
      status: state.status,
      busy: true,
    );
    final times = LineTimes();
    try {
      final read = await _readStatus(times);
      if (gone()) return;
      final status = read.status;
      _log(describeStatus(status));
      _log('status times: $times');
      state = ConnectionState(
        host: host,
        outcome: ConnectOutcome.ok,
        status: status,
      );
      await ref
          .read(recentsProvider.notifier)
          .remember(host, mac: _mac, build: status.trustedBuild ?? 0);
      final spent = spentUpdateNotes(
        openDashBuild: status.trustedBuild,
        lastNotifiedOpenDash: ref.read(prefsProvider).lastNotifiedOpenDash,
        companionBuild: 0,
        lastNotifiedCompanion: 0,
      );
      for (final note in spent) {
        unawaited(ref.read(clearUpdateNoteProvider)(note));
      }
      if (gone()) return;
      if (read.pending == 0) {
        await ref.read(phoneNoticesProvider.notifier).sync(status, _adb);
      } else {
        _unchecked = read;
        resumeAppCheck();
      }
    } on ScooterNotReady {
      if (gone()) return;
      _log("status: the scooter's package manager isn't answering yet");
      state = ConnectionState(
        host: host,
        outcome: ConnectOutcome.busy,
        error:
            'The scooter is still starting. Give it a moment, then reconnect.',
      );
    } on AdbFailure catch (e) {
      if (gone()) return;
      _log(
        'status read failed: ${e.message}${e.cause == null ? '' : ' [${maskAddresses(e.cause!)}]'}',
      );
      _log('status times: $times');
      state = ConnectionState(
        host: host,
        outcome: ConnectOutcome.unreachable,
        error: e.message,
      );
    }
  }

  /// A scooter that has just restarted answers adb before Android is up.
  Future<StatusRead> _readStatus(LineTimes times) async {
    final mine = _dialled;
    Future<StatusRead> read() => readScooter(
      _adb,
      prefs: ref.read(prefsProvider),
      times: times,
      stopped: () => mine != _dialled || !ref.mounted,
      onApps: (done, total) {
        if (mine == _dialled && ref.mounted) {
          ref.read(connectProgressProvider.notifier).to(ConnectStep.apps, done: done, total: total);
        }
      },
    );
    for (final seconds in _whileBusy) {
      try {
        return await read();
      } on ScooterNotReady {
        await ref.read(pauseProvider)(Duration(seconds: seconds));
        if (mine != _dialled) rethrow;
      }
    }
    return read();
  }

  /// Leaves the apps' signers unread for now: something the rider started
  /// has the link to itself, and a check that times out must not drop it.
  /// The apps stay "checking" until [resumeAppCheck].
  void holdAppCheck() {
    _check++;
    ref.read(appCheckProvider.notifier).clear();
  }

  /// Reads the signers still to be read of the status shown, if any.
  void resumeAppCheck() {
    final read = _unchecked;
    if (read == null || !state.connected || state.busy) return;
    if (!identical(state.status?.read, read.status.read)) return;
    if (ref.read(operationProvider)?.running ?? false) return;
    unawaited(_checkApps(read));
  }

  Future<void> _checkApps(StatusRead read) async {
    final mine = ++_check;
    bool stopped() => mine != _check || !ref.mounted;
    final times = LineTimes();
    final clock = Stopwatch()..start();
    try {
      final status = await checkApps(
        _adb,
        read,
        prefs: ref.read(prefsProvider),
        times: times,
        stopped: stopped,
        onApps: (done, total) {
          if (!stopped()) ref.read(appCheckProvider.notifier).show(done, total);
        },
      );
      if (status == null || stopped()) return;
      _unchecked = null;
      ref.read(appCheckProvider.notifier).clear();
      state = ConnectionState(host: state.host, outcome: ConnectOutcome.ok, status: status);
      _log('apps checked: ${read.pending} in ${seconds(clock.elapsed)}: $times');
      await ref.read(phoneNoticesProvider.notifier).sync(status, _adb);
    } on AdbFailure catch (e) {
      if (stopped()) return;
      ref.read(appCheckProvider.notifier).clear();
      _log('app check failed: ${e.message}${e.cause == null ? '' : ' [${maskAddresses(e.cause!)}]'}');
      _unchecked = null;
      state = ConnectionState(host: state.host, outcome: ConnectOutcome.unreachable, error: e.message);
    }
  }

  /// Before something is sent: [connected] only flips after a command fails,
  /// so the link is tried with one quick line, and a dead one is dialled
  /// again once, all within [within]. Null when the scooter answers; else
  /// what went wrong, for the app's log (the caller tells the rider).
  Future<String?> ensureLink({
    Duration within = const Duration(seconds: 15),
  }) async {
    final host = state.host;
    if (host == null) return 'no scooter chosen';
    final clock = Stopwatch()..start();
    var cause = await _probe(const Duration(seconds: 4));
    if (cause == null) return null;
    _log('link to $_label dead before a send: ${maskAddresses(cause)}');
    try {
      final left = within - clock.elapsed;
      final outcome = await _dial(
        host,
        'reconnect',
        const [2, 3],
        (o) => o == ConnectOutcome.busy,
        () => clock.elapsed >= within,
      ).timeout(left.isNegative ? Duration.zero : left);
      if (outcome == ConnectOutcome.ok) {
        cause = await _probe(const Duration(seconds: 4));
      } else {
        cause = 'reconnect: ${outcome.name}';
      }
    } on TimeoutException {
      cause = 'reconnect: no answer in ${within.inSeconds} s';
    } catch (e) {
      cause = 'reconnect: ${e.runtimeType}';
    }
    _log(
      cause == null
          ? '$_label answered again after ${clock.elapsed.inSeconds} s'
          : 'could not reach $_label again: ${maskAddresses(cause)}',
    );
    return cause;
  }

  /// Before an install that follows a restart of OpenDash, which can drop
  /// the link: tried with one quick line, and a dead one brought back as
  /// after a restart ([comeBack], access set up again when asked), for up to
  /// [within]. Null when the scooter answers; else why not, for the log.
  Future<String?> relink({Duration within = const Duration(seconds: 20)}) async {
    if (state.host == null) return 'no scooter chosen';
    final clock = Stopwatch()..start();
    final cause = await _probe(const Duration(seconds: 4));
    if (cause == null) return null;
    _log('link to $_label dead before an install: ${maskAddresses(cause)}');
    if (!await comeBack(() => clock.elapsed >= within)) return 'reconnect: no answer in ${within.inSeconds} s';
    return _probe(const Duration(seconds: 4));
  }

  Future<String?> _probe(Duration within) async {
    try {
      final r = await _adb.shell('echo ok').timeout(within);
      return r.exitCode == 0 ? null : 'probe: exit ${r.exitCode}';
    } on AdbFailure catch (e) {
      return 'probe: ${e.cause ?? e.message}';
    } on TimeoutException {
      return 'probe: no answer in ${within.inSeconds} s';
    } catch (e) {
      return 'probe: ${e.runtimeType}';
    }
  }

  /// Dials the scooter last chosen again, as the rider's Reconnect.
  Future<void> reconnect() async {
    final host = state.host;
    if (host == null || state.busy) return;
    await connect(host, mac: _mac, manual: _label == 'manual address');
  }

  void _log(String line) => ref.read(appLogProvider).add(line);

  Future<void> disconnect({bool restarting = false}) async {
    _log('disconnect');
    _dialled++;
    holdAppCheck();
    _unchecked = null;
    _adb.onSigningIn = null;
    if (ref.read(connectProgressProvider.notifier).end() case final took?) _log('connect stopped after: $took');
    state = restarting
        ? ConnectionState(
            host: state.host,
            outcome: ConnectOutcome.unreachable,
            error: 'Wait for the scooter to finish starting, then reconnect.',
          )
        : const ConnectionState();
    await _adb.disconnect();
  }
}

final connectionProvider =
    NotifierProvider<ConnectionNotifier, ConnectionState>(
      ConnectionNotifier.new,
    );

/// The OpenDash build on the scooter: read now when connected, else the one
/// last seen on the most recent scooter (0 = seen without OpenDash).
final knownBuildProvider = Provider<int?>((ref) {
  final conn = ref.watch(connectionProvider);
  if (conn.status != null) return conn.status!.trustedBuild;
  final recents = ref.watch(recentsProvider);
  final b = recents.isEmpty ? null : recents.first.build;
  return b == 0 ? null : b;
});

/// "Beta updates" as the rider set it in this app, kept; null while they haven't.
class BetaPick extends Notifier<bool?> {
  @override
  bool? build() => ref.read(prefsProvider).betaUpdates;

  Future<void> set(bool on) async {
    state = on;
    await ref.read(prefsProvider).setBetaUpdates(on);
  }
}

final betaPickProvider = NotifierProvider<BetaPick, bool?>(BetaPick.new);

/// The channel releases are looked up on, for OpenDash and for this app:
/// the rider's pick, else the connected OpenDash's own, else stable.
final betaChannelProvider = Provider<bool>(
  (ref) => channelShown(
    ref.watch(connectionProvider.select((c) => c.status)),
    ref.watch(betaPickProvider),
  ),
);

final openDashReleaseProvider = FutureProvider<ReleaseCheck>((ref) async {
  final prefs = ref.read(prefsProvider);
  final check = await checkRelease(
    prefs,
    ref.watch(httpProvider),
    repo: kOpenDashRepo,
    jsonAsset: 'opendash-release.json',
    beta: ref.watch(betaChannelProvider),
    log: ref.read(appLogProvider).add,
  );
  // A kept build a newer release has passed is no longer offered nearby.
  if (check is ReleaseFound) await dropSuperseded(prefs, heldBuild(prefs), check.release);
  return check;
});

final companionReleaseProvider = FutureProvider<ReleaseCheck>(
  (ref) => checkRelease(
    ref.read(prefsProvider),
    ref.watch(httpProvider),
    repo: kCompanionRepo,
    jsonAsset: 'companion-release.json',
    beta: ref.watch(betaChannelProvider),
    log: ref.read(appLogProvider).add,
  ),
);

/// A companion release that says this build is too old to go on with:
/// the app shows only its update until it is installed. Never while an
/// operation runs, nor when the check failed.
final companionUpdateRequiredProvider = Provider<Release?>((ref) {
  if (kCompanionCertSha256.isEmpty) return null;
  final check = ref.watch(companionReleaseProvider).value;
  if (check is! ReleaseFound ||
      !updateRequired(check.release, installedBuild: kCompanionBuild)) {
    return null;
  }
  return check.release;
});

class SkipNotifier extends Notifier<int> {
  SkipNotifier(this.companion);
  final bool companion;

  @override
  int build() => companion
      ? ref.read(prefsProvider).skippedCompanion
      : ref.read(prefsProvider).skippedOpenDash;

  Future<void> skip(int b) async {
    state = b;
    final p = ref.read(prefsProvider);
    await (companion ? p.setSkippedCompanion(b) : p.setSkippedOpenDash(b));
  }
}

/// "Later" keeps an update's banner away this long. Until 2026-12-22 the
/// only way to put a banner away was the permanent Skip, which riders
/// pressed meaning "not now".
const updateLaterQuiet = Duration(days: 3);

/// Whether [later] ("build:ms") puts [build] off at [now].
bool updatePutOff(String later, int build, DateTime now) {
  final p = later.split(':');
  if (p.length != 2 || int.tryParse(p[0]) != build) return false;
  final at = int.tryParse(p[1]);
  if (at == null) return false;
  final gone = now.millisecondsSinceEpoch - at;
  return gone >= 0 && gone < updateLaterQuiet.inMilliseconds;
}

class LaterNotifier extends Notifier<String> {
  LaterNotifier(this.companion);
  final bool companion;

  @override
  String build() => companion ? ref.read(prefsProvider).laterCompanion : ref.read(prefsProvider).laterOpenDash;

  Future<void> later(int b) async {
    state = '$b:${DateTime.now().millisecondsSinceEpoch}';
    final p = ref.read(prefsProvider);
    await (companion ? p.setLaterCompanion(state) : p.setLaterOpenDash(state));
  }
}

final laterOpenDashProvider = NotifierProvider<LaterNotifier, String>(() => LaterNotifier(false));
final laterCompanionProvider = NotifierProvider<LaterNotifier, String>(() => LaterNotifier(true));

final skippedOpenDashProvider = NotifierProvider<SkipNotifier, int>(
  () => SkipNotifier(false),
);
final skippedCompanionProvider = NotifierProvider<SkipNotifier, int>(
  () => SkipNotifier(true),
);

class OperationState {
  const OperationState(
    this.title,
    this.steps, {
    required this.running,
    this.background = false,
    this.manual,
    this.cancelled = false,
    this.remindsOfUpdates = false,
    this.doneNote,
    this.viewLivePreview = false,
    this.replace,
    this.onScooter = true,
    this.cancelNote,
  });
  final String title;

  /// [Operation.cancelNote].
  final String? cancelNote;

  /// A send failed on a link that did not come back ([kLostScooter]).
  bool get offersReconnect =>
      !running &&
      steps.any(
        (s) =>
            (s.state == StepState.failed || s.state == StepState.warning) &&
            s.detail == kLostScooter,
      );

  /// [Operation.replace].
  final ReplaceRetry? replace;

  /// Android refused the install for its key, and the same install with the
  /// OpenDash there removed first can be offered.
  bool get offersReplace => !running && replace != null && failedOnKey(steps);

  /// [Operation.doneNote].
  final String? doneNote;

  /// [Operation.viewLivePreview].
  final bool viewLivePreview;

  /// [Operation.onScooter].
  final bool onScooter;

  /// [Operation.remindsOfUpdates].
  final bool remindsOfUpdates;

  /// The rider stopped it.
  final bool cancelled;

  /// [Operation.manual]: offered once it has failed.
  final ManualRoute? manual;
  final List<OpStep> steps;
  final bool running;

  /// Started by the app itself (an automatic send): shown inline, not on
  /// the progress screen.
  final bool background;

  bool get failed => steps.any((s) => s.state == StepState.failed);
}

class OperationNotifier extends Notifier<OperationState?> {
  @override
  OperationState? build() => null;

  bool get running => state?.running ?? false;

  Operation? _current;

  Future<void> start(Operation op, {bool background = false}) async {
    if (running) return;
    ref.read(connectionProvider.notifier).holdAppCheck();
    final connection = ref.read(connectionProvider);
    _current = op;
    state = OperationState(
      op.title,
      op.steps,
      running: true,
      background: background,
      manual: op.manual,
      remindsOfUpdates: op.remindsOfUpdates,
      doneNote: op.doneNote,
      viewLivePreview: op.viewLivePreview,
      replace: op.replace,
      onScooter: op.onScooter,
    );
    await for (final steps in op.run()) {
      state = OperationState(
        op.title,
        steps,
        running: true,
        background: background,
        manual: op.manual,
        remindsOfUpdates: op.remindsOfUpdates,
        doneNote: op.doneNote,
        viewLivePreview: op.viewLivePreview,
        replace: op.replace,
        onScooter: op.onScooter,
      );
    }
    state = OperationState(
      op.title,
      state!.steps,
      running: false,
      background: background,
      manual: op.manual,
      cancelled: op.cancelled,
      remindsOfUpdates: op.remindsOfUpdates,
      doneNote: op.doneNote,
      viewLivePreview: op.viewLivePreview,
      replace: op.replace,
      onScooter: op.onScooter,
      cancelNote: op.cancelNote,
    );
    _current = null;
    // Sent or installed: the notification that asked for it has been answered.
    if (op.remindsOfUpdates && !state!.failed && !state!.cancelled) {
      unawaited(ref.read(clearUpdateNoteProvider)(UpdateNote.openDash));
    }
    final log = ref.read(appLogProvider);
    log.add(describeOperation(op.title, state!.steps, background: background));
    if (state!.steps.any((s) => s.id == kReplaceStepId)) {
      log.add('replace OpenDash: ${replaceOutcome(state!.steps)}');
    }
    op.background?.then(
      log.add,
      onError: (Object e) => log.add('after "${op.title}": ${e.runtimeType}'),
    );
    final conn = ref.read(connectionProvider.notifier);
    if (!identical(connection, ref.read(connectionProvider))) {
      conn.resumeAppCheck();
      return;
    }
    final linkEndingStepRan = op.steps.any(
      (s) =>
          s.endsConnection &&
          (s.state == StepState.done ||
              s.state == StepState.warning ||
              s.state == StepState.cancelled),
    );
    if (linkEndingStepRan) {
      await conn.disconnect(restarting: true);
    } else {
      await conn.refresh();
    }
  }

  /// Stop a running operation. Its running step is recorded as cancelled at
  /// once; the in-flight push/install is aborted in place (without dropping
  /// the connection), so the rider keeps working.
  Future<void> cancel() async {
    final op = _current;
    if (op == null || !running) return;
    op.cancel();
    await ref.read(adbProvider).cancelTransfer();
  }

  void clear() {
    if (!running) state = null;
  }
}

final operationProvider = NotifierProvider<OperationNotifier, OperationState?>(
  OperationNotifier.new,
);

final actionsEnabledProvider = Provider<bool>((ref) {
  final conn = ref.watch(connectionProvider);
  final op = ref.watch(operationProvider);
  return ref.watch(ackProvider) &&
      conn.connected &&
      !conn.busy &&
      !(op?.running ?? false);
});

/// One line for the app's log: what the scooter looked like.
String describeStatus(ScooterStatus s) {
  if (!s.isOlaHeadUnit) return 'status: not an Ola head unit';
  final od = s.openDashInstalled
      ? 'OpenDash ${s.openDashVersion} (build ${s.openDashBuild})'
      : 'OpenDash not installed';
  return 'status: $od, home ${s.openDashIsHome ? 'OpenDash' : 'stock'}, density ${s.density}, '
      '${s.otherApps.where((a) => !a.isOpenDash).length} other apps';
}

/// The app's log entry for a finished operation: every step and how it went.
String describeOperation(
  String title,
  List<OpStep> steps, {
  bool background = false,
}) => [
  '${background ? 'background ' : ''}operation "$title":',
  for (final st in steps)
    '  ${st.state.name.padRight(7)} ${st.label}'
        '${st.took == null ? '' : ' (${(st.took!.inMilliseconds / 1000).toStringAsFixed(1)} s)'}'
        '${st.detail == null ? '' : ': ${st.detail}'}'
        '${st.cause == null ? '' : ' [${maskAddresses(st.cause!)}]'}',
].join('\n');

/// What [diagnosticsProvider] gives. The tests' config swaps it for a fake
/// service that can't be reached: a real channel leaves timers behind.
DiagnosticsShell Function(String host) defaultDiagnostics = GrpcDiagnostics.new;

/// The head unit's root diagnostics service, by host.
final diagnosticsProvider = Provider<DiagnosticsShell Function(String host)>((ref) => defaultDiagnostics);

/// Whether Ola's firmware updates are blocked on the connected scooter: read
/// once when it connects and again after each status read (an operation
/// ends with one), never polled. Null while nothing is connected.
final firmwareBlockStatusProvider = FutureProvider.autoDispose<FirmwareBlockState?>((ref) async {
  final host = ref.watch(connectionProvider.select((c) => c.connected ? c.host : null));
  // Not again when only the apps' signers have come.
  final read = ref.watch(connectionProvider.select((c) => c.status?.read ?? c.status));
  if (host == null || read == null) return null;
  final state = await readFirmwareBlockAt(host, ref.read(diagnosticsProvider));
  ref.read(appLogProvider).add('firmware block: ${state.name}');
  return state;
});
