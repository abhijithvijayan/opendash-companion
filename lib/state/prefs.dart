import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Raised when the acknowledgement's text changes, so it is shown again.
const kAckVersion = 1;

class Recent {
  const Recent(this.host, {this.mac, this.addresses = const [], this.build, this.seen = 0});

  /// The preferred/display address (IPv4 once the scooter exposes one).
  final String host;

  /// Device identity (NIC MAC) when known, so the same scooter stays one
  /// entry even as the address it answers on changes with its mode.
  final String? mac;

  /// Every address this scooter has been reached at.
  final List<String> addresses;

  /// The OpenDash build last seen on this scooter.
  final int? build;
  final int seen;

  Map<String, Object?> toJson() =>
      {'host': host, 'mac': mac, 'addresses': addresses, 'build': build, 'seen': seen};

  static Recent? fromJson(Object? m) {
    if (m is! Map || m['host'] is! String) return null;
    final host = m['host'] as String;
    final a = m['addresses'];
    return Recent(
      host,
      mac: m['mac'] as String?,
      // Pre-identity entries had only a host; keep it as the sole address.
      addresses: a is List ? [for (final x in a) if (x is String) x] : [host],
      build: m['build'] as int?,
      seen: m['seen'] as int? ?? 0,
    );
  }
}

class Prefs {
  Prefs(this._p);
  final SharedPreferences _p;

  bool get ackAccepted => (_p.getInt('ack_version') ?? 0) >= kAckVersion;
  Future<void> acceptAck() => _p.setInt('ack_version', kAckVersion);

  List<Recent> get recents {
    try {
      final list = jsonDecode(_p.getString('recents') ?? '[]') as List;
      return [for (final m in list) ?Recent.fromJson(m)];
    } catch (_) {
      return const [];
    }
  }

  Future<void> setRecents(List<Recent> r) => _p.setString('recents', jsonEncode([for (final x in r) x.toJson()]));

  Map<String, String> get _priorModes {
    try {
      final m = jsonDecode(_p.getString('prior_scootermode') ?? '{}') as Map;
      return {for (final e in m.entries) if (e.key is String && e.value is String) e.key as String: e.value as String};
    } catch (_) {
      return {};
    }
  }

  /// The scooter's mode before we provisioned it, to restore on uninstall.
  String? priorScooterMode(String host) => _priorModes[host];
  Future<void> setPriorScooterMode(String host, String mode) =>
      _p.setString('prior_scootermode', jsonEncode({..._priorModes, host: mode}));
  Future<void> clearPriorScooterMode(String host) =>
      _p.setString('prior_scootermode', jsonEncode({..._priorModes}..remove(host)));

  int get skippedOpenDash => _p.getInt('skipped_opendash') ?? 0;
  Future<void> setSkippedOpenDash(int b) => _p.setInt('skipped_opendash', b);
  int get skippedCompanion => _p.getInt('skipped_companion') ?? 0;
  Future<void> setSkippedCompanion(int b) => _p.setInt('skipped_companion', b);

  bool get notifyUpdates => _p.getBool('notify_updates') ?? true;
  Future<void> setNotifyUpdates(bool v) => _p.setBool('notify_updates', v);
  int get lastNotifiedOpenDash => _p.getInt('last_notified_opendash') ?? 0;
  Future<void> setLastNotifiedOpenDash(int b) => _p.setInt('last_notified_opendash', b);
  int get lastNotifiedCompanion => _p.getInt('last_notified_companion') ?? 0;
  Future<void> setLastNotifiedCompanion(int b) => _p.setInt('last_notified_companion', b);

  /// "Beta updates" as the rider set it here; null while they haven't.
  bool? get betaUpdates => _p.getBool('beta_updates');
  Future<void> setBetaUpdates(bool v) => _p.setBool('beta_updates', v);

  bool get makeHome => _p.getBool('make_home') ?? true;
  Future<void> setMakeHome(bool v) => _p.setBool('make_home', v);
}
