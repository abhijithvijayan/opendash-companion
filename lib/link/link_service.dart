import 'dart:convert';

import 'package:http/http.dart' as http;

import '../state/prefs.dart';
import 'link_client.dart';
import 'link_config.dart';
import 'link_policy.dart';

/// Ties the control-plane client, the failsafe policy and stored state into one
/// decision the install/update flow can call. All IO (http, clock) is injected,
/// so it is fully testable; it never throws.
class LinkService {
  LinkService({
    required this.prefs,
    required this.client,
    required this.base,
    required this.key,
    required this.deviceId,
    this.now = _wallClock,
    this.backoff = const LinkBackoff(),
  });

  final Prefs prefs;
  final http.Client client;

  /// Control-plane URL; null (or an empty [key]) disables the link entirely.
  final Uri? base;

  /// Build-injected shared key; empty disables the link.
  final String key;
  final String deviceId;
  final int Function() now;
  final LinkBackoff backoff;

  static int _wallClock() => DateTime.now().millisecondsSinceEpoch;

  /// Runs at all only when the rider's toggle is on and a base URL + key exist.
  bool get configured => prefs.linkForUpdates && base != null && key.isNotEmpty;

  LinkConfig? get cachedConfig {
    final j = prefs.linkConfigJson;
    return j == null ? null : LinkConfig.parse(j);
  }

  /// Decide, and if needed fetch, the config to hand the scooter for the update
  /// link. Returns null when the link should not be used now: disabled, the
  /// normal path already works, or there is no usable config. Fail-safe: a
  /// control-plane outage keeps the link on the last-good config, and recent
  /// failures back off instead of hammering.
  Future<LinkConfig?> resolve({required bool normalPathWorks}) async {
    if (!configured || normalPathWorks) return null;
    return _fetchOrCached();
  }

  /// Config to provision during an install/update so the scooter can bring the
  /// link up later on its own data. Independent of whether the phone's own path
  /// works (the phone has internet here); still caches and backs off. Null when
  /// unconfigured so the handoff carries only an enable/disable flag.
  Future<LinkConfig?> configForHandoff() async {
    if (base == null || key.isEmpty) return null;
    return _fetchOrCached();
  }

  /// Fresh cached config, else a fetch (unless backing off), else last-good.
  Future<LinkConfig?> _fetchOrCached() async {
    final n = now();
    final cached = cachedConfig;
    final cachedUsable = (cached != null && cached.usable) ? cached : null;

    final fresh = cached != null &&
        !shouldRefreshConfig(ttlSec: cached.ttlSec, fetchedAtMs: prefs.linkConfigAt, nowMs: n);
    if (fresh) return cachedUsable;

    // Stale or missing. Don't hammer a failing control plane: serve last-good.
    if (backoff.inCooldown(failures: prefs.linkFailures, lastAttemptMs: prefs.linkLastAttempt, nowMs: n)) {
      return cachedUsable;
    }

    final res = await fetchLinkConfig(client: client, base: base!, deviceId: deviceId, key: key);
    switch (res) {
      case LinkFetchOk(:final config):
        await prefs.saveLinkConfig(jsonEncode(config.toJson()), n);
        await prefs.recordLinkAttempt(ok: true, atMs: n);
        return config.usable ? config : null; // empty endpoints = kill switch
      case LinkFetchDenied():
      case LinkFetchUnavailable():
        await prefs.recordLinkAttempt(ok: false, atMs: n);
        return cachedUsable; // outage / refusal: keep last-good
    }
  }
}
