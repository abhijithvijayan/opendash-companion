// How the companion decides whether to lean on the OpenDash update link, and
// how hard to retry.
//
// Failsafe by design: the link is only ever a fallback for when the scooter is
// on its own data, it never blocks the normal update path, and it backs off
// fast when it is not working so a flaky link cannot turn into a hot loop.

class LinkBackoff {
  const LinkBackoff({
    this.base = const Duration(seconds: 30),
    this.max = const Duration(minutes: 30),
  });

  final Duration base;
  final Duration max;

  /// Cooldown after [failures] consecutive failures (1-based). Exponential from
  /// [base], capped at [max]. Zero failures means no cooldown.
  Duration cooldown(int failures) {
    if (failures <= 0) return Duration.zero;
    final shift = failures - 1 > 20 ? 20 : failures - 1; // guard against overflow
    final ms = base.inMilliseconds * (1 << shift);
    return ms >= max.inMilliseconds ? max : Duration(milliseconds: ms);
  }

  bool inCooldown({required int failures, required int lastAttemptMs, required int nowMs}) {
    if (failures <= 0) return false;
    return nowMs - lastAttemptMs < cooldown(failures).inMilliseconds;
  }
}

/// Whether to attempt the update link now. Rules, in order:
///  - off when the rider disabled it;
///  - never when the normal path already works (prefer Wi-Fi/LAN — the link is
///    only for when the scooter is on its own data);
///  - never while backing off from recent failures.
bool shouldUseLink({
  required bool enabled,
  required bool normalPathWorks,
  required int failures,
  required int lastAttemptMs,
  required int nowMs,
  LinkBackoff backoff = const LinkBackoff(),
}) {
  if (!enabled) return false;
  if (normalPathWorks) return false;
  if (backoff.inCooldown(failures: failures, lastAttemptMs: lastAttemptMs, nowMs: nowMs)) return false;
  return true;
}

/// Whether the cached config is stale and should be refreshed from the control
/// plane. Always refresh when never fetched or when the TTL has elapsed.
bool shouldRefreshConfig({
  required int ttlSec,
  required int fetchedAtMs,
  required int nowMs,
}) {
  if (ttlSec <= 0 || fetchedAtMs <= 0) return true;
  return nowMs - fetchedAtMs >= ttlSec * 1000;
}
