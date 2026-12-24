import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether this build may use OpenDash's app list to offer apps and themes.
/// A speed bump, not a lock: a copy signed with another key has to bring a
/// list of its own. Notices, flagged-app warnings and OpenDash's own
/// install never ask.
enum CatalogStanding {
  official,

  /// No pinned key (a dev, test or CI build) or a debug build.
  developer,

  /// The app's own signer could not be read: never held against a rider.
  unreadable,

  /// Signed, as read, by a key other than the official one.
  unofficial;

  bool get allowed => this != unofficial;
}

/// The standing of a build pinned to [pinned] (empty when none), signed with
/// [own] (null or empty when it could not be read).
CatalogStanding catalogStanding({required String pinned, required bool debug, required List<String>? own}) {
  if (pinned.isEmpty || debug) return CatalogStanding.developer;
  if (own == null || own.isEmpty) return CatalogStanding.unreadable;
  final pin = pinned.toLowerCase();
  return own.any((c) => c.toLowerCase() == pin) ? CatalogStanding.official : CatalogStanding.unofficial;
}

abstract final class OfficialBuild {
  static CatalogStanding _standing = CatalogStanding.developer;

  static CatalogStanding get standing => _standing;

  /// Reads the app's own signer once and logs an unofficial build. Anything
  /// that goes wrong leaves the build allowed.
  static Future<CatalogStanding> settle({
    required String pinned,
    required Future<List<String>> Function() readOwn,
    void Function(String line)? log,
    bool debug = kDebugMode,
  }) async {
    List<String>? own;
    if (pinned.isNotEmpty && !debug) {
      try {
        own = await readOwn().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    _standing = catalogStanding(pinned: pinned, debug: debug, own: own);
    if (_standing == CatalogStanding.unofficial) {
      log?.call('official build: no, signed by another key (${own!.length} cert(s)); app list offers withheld');
    }
    return _standing;
  }

  @visibleForTesting
  static set standingForTest(CatalogStanding s) => _standing = s;
}

/// Whether catalogue apps and themes are offered here. Overridden in tests.
final catalogOffersProvider = Provider<bool>((ref) => OfficialBuild.standing.allowed);
