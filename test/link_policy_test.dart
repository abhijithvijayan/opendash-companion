import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/link/link_policy.dart';

void main() {
  group('LinkBackoff', () {
    const b = LinkBackoff(base: Duration(seconds: 30), max: Duration(minutes: 30));

    test('no cooldown with zero failures', () {
      expect(b.cooldown(0), Duration.zero);
    });

    test('grows exponentially from the base', () {
      expect(b.cooldown(1), const Duration(seconds: 30));
      expect(b.cooldown(2), const Duration(seconds: 60));
      expect(b.cooldown(3), const Duration(seconds: 120));
    });

    test('is capped at max', () {
      expect(b.cooldown(20), const Duration(minutes: 30));
      expect(b.cooldown(1000), const Duration(minutes: 30));
    });

    test('inCooldown is true only inside the window', () {
      // 2 failures -> 60s window
      expect(b.inCooldown(failures: 2, lastAttemptMs: 1000, nowMs: 1000 + 59000), isTrue);
      expect(b.inCooldown(failures: 2, lastAttemptMs: 1000, nowMs: 1000 + 60000), isFalse);
      expect(b.inCooldown(failures: 0, lastAttemptMs: 1000, nowMs: 1000), isFalse);
    });
  });

  group('shouldUseLink (failsafe order)', () {
    int now = 1_000_000;

    test('off when the rider disabled it', () {
      expect(shouldUseLink(enabled: false, normalPathWorks: false, failures: 0, lastAttemptMs: 0, nowMs: now), isFalse);
    });

    test('never when the normal path already works (prefer Wi-Fi/LAN)', () {
      expect(shouldUseLink(enabled: true, normalPathWorks: true, failures: 0, lastAttemptMs: 0, nowMs: now), isFalse);
    });

    test('never while backing off from recent failures', () {
      expect(
        shouldUseLink(enabled: true, normalPathWorks: false, failures: 3, lastAttemptMs: now, nowMs: now + 1000),
        isFalse,
      );
    });

    test('yes when enabled, normal path down, and past any cooldown', () {
      expect(
        shouldUseLink(enabled: true, normalPathWorks: false, failures: 3, lastAttemptMs: now, nowMs: now + 10 * 60 * 1000),
        isTrue,
      );
      expect(shouldUseLink(enabled: true, normalPathWorks: false, failures: 0, lastAttemptMs: 0, nowMs: now), isTrue);
    });
  });

  group('shouldRefreshConfig', () {
    test('refresh when never fetched', () {
      expect(shouldRefreshConfig(ttlSec: 3600, fetchedAtMs: 0, nowMs: 5000), isTrue);
    });

    test('keep fresh config inside its TTL', () {
      expect(shouldRefreshConfig(ttlSec: 3600, fetchedAtMs: 1000, nowMs: 1000 + 3599 * 1000), isFalse);
    });

    test('refresh once TTL has elapsed', () {
      expect(shouldRefreshConfig(ttlSec: 3600, fetchedAtMs: 1000, nowMs: 1000 + 3600 * 1000), isTrue);
    });
  });
}
