import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../flows.dart';
import '../releases/release.dart';
import '../scooter/operations.dart';
import 'providers.dart';

/// Whether the app sends [r] to the scooter without being asked: only when
/// OpenDash checks for updates by itself, never a build skipped on either
/// side or already sent, and a pre-release only to an OpenDash on the beta
/// channel.
bool shouldAutoSend(Release r, ScooterStatus s, {required int companionSkipped}) {
  final accepts = s.accepts;
  // A copy signed by another key can claim any build: nothing is sent to it.
  final installed = s.trustedBuild;
  if (accepts == null || !accepts.auto || installed == null) return false;
  if (r.build <= installed) return false;
  if (r.prerelease && accepts.beta != true) return false;
  if (r.build == accepts.skipped || r.build == companionSkipped) return false;
  return s.stagedBuild != r.build;
}

/// How long the app waits, once it would send an update by itself, for the
/// rider to choose first: Install now, Send now, or Don't send.
final autoSendDelayProvider = Provider<Duration>((ref) => const Duration(seconds: 10));

/// A send the app will start by itself at [at], unless the rider chooses.
class AutoSendPending {
  const AutoSendPending({required this.host, required this.release, required this.at});
  final String host;
  final Release release;
  final DateTime at;
}

/// Sends a new OpenDash release to a connected scooter when OpenDash wants
/// it (its automatic updates are on), once per scooter and build in a
/// session, and not at once: [AutoSendPending] counts down first, so a rider
/// who would rather install now, or not have it sent, can say so.
class AutoSendNotifier extends Notifier<AutoSendPending?> {
  final _tried = <String>{};
  Timer? _timer;

  @override
  AutoSendPending? build() {
    ref.listen(connectionProvider, (_, _) => _consider());
    ref.listen(openDashReleaseProvider, (_, _) => _consider());
    ref.onDispose(() => _timer?.cancel());
    // A scooter and a release already there when this starts count too.
    Future.microtask(_consider);
    return null;
  }

  /// What would be sent now, or null.
  ({String host, Release release})? _candidate() {
    final conn = ref.read(connectionProvider);
    final status = conn.status;
    final release = ref.read(openDashReleaseProvider).value;
    if (!conn.connected || conn.busy || status == null || release is! ReleaseFound) return null;
    if (!ref.read(ackProvider) || ref.read(operationProvider.notifier).running) return null;
    final r = release.release;
    if (!shouldAutoSend(r, status, companionSkipped: ref.read(skippedOpenDashProvider))) return null;
    return (host: conn.host!, release: r);
  }

  void _consider() {
    final pending = state;
    final next = _candidate();
    // Another scooter, another build, or nothing to send any more: the
    // countdown is off. A running operation only holds it.
    if (pending != null && (next == null || next.host != pending.host || next.release.build != pending.release.build)) {
      if (ref.read(operationProvider.notifier).running) return;
      _clear();
    }
    if (next == null || state != null || _tried.contains('${next.host}#${next.release.build}')) return;
    final delay = ref.read(autoSendDelayProvider);
    state = AutoSendPending(host: next.host, release: next.release, at: DateTime.now().add(delay));
    _timer = Timer(delay, sendNow);
  }

  void _clear() {
    _timer?.cancel();
    _timer = null;
    state = null;
  }

  /// Ends the countdown and sends, when it still applies.
  void sendNow() {
    final pending = state;
    _clear();
    if (pending == null) return;
    final next = _candidate();
    if (next == null || next.host != pending.host || next.release.build != pending.release.build) return;
    _tried.add('${next.host}#${next.release.build}');
    ref.read(operationProvider.notifier).start(
          sendToScooterOps(ref.read(adbProvider), ref.read(httpProvider), next.release, ref.read(downloadDirProvider),
              inspect: ref.read(inspectProvider), manual: false),
          background: true,
        );
  }

  /// The rider chose: Install now, or Don't send. Nothing is sent by itself
  /// to this scooter for this build again in the session.
  void hold() {
    final pending = state;
    if (pending != null) _tried.add('${pending.host}#${pending.release.build}');
    _clear();
  }
}

final autoSendProvider = NotifierProvider<AutoSendNotifier, AutoSendPending?>(AutoSendNotifier.new);
