import 'catalog.dart';
import 'catalog_format.dart';

/// An app OpenDash offers on its Apps screen, as its app list has it.
class KnownApp {
  const KnownApp(
    this.tile,
    this.signer, [
    this.appName,
    this.hidden = false,
    this.revoked = false,
    this.minOpenDash = 0,
    this.beta = false,
    this.skipVersions = const [],
    this.maxVersion = '',
  ]);

  /// An entry of OpenDash's app list. Throws on one without a name, or with
  /// holds of the wrong type, as OpenDash drops such an entry.
  factory KnownApp.fromJson(Map<String, Object?> j) {
    final appName = j['appName'] as String? ?? '';
    return KnownApp(
      j['name']! as String,
      (j['signer'] as String? ?? '').toLowerCase(),
      appName.isEmpty ? null : appName,
      j['hidden'] as bool? ?? false,
      j['revoked'] as bool? ?? false,
      j['minOpenDash'] as int? ?? 0,
      isBeta(j),
      List<String>.unmodifiable(j['skipVersions'] as List? ?? const <String>[]),
      j['maxVersion'] as String? ?? '',
    );
  }

  /// What OpenDash's tile calls it ("Android Auto").
  final String tile;

  /// The app's own name, where it differs from [tile] ("Headunit Revived").
  final String? appName;

  /// SHA-256 of the certificate its developer signs releases with; empty
  /// when the list gives none.
  final String signer;

  /// No longer offered to riders who don't have it.
  final bool hidden;

  /// Pulled: OpenDash asks riders who have it to remove it.
  final bool revoked;

  /// The first OpenDash build that offers it.
  final int minOpenDash;

  /// On the beta channel: offered only to riders on it.
  final bool beta;

  /// Versions found bad in testing, and the newest OpenDash offers ('' for
  /// no limit).
  final List<String> skipVersions;
  final String maxVersion;

  /// Whether OpenDash holds riders off [version] and offers the way back.
  bool badVersion(String? version) =>
      version != null && versionHeld({'skipVersions': skipVersions, 'maxVersion': maxVersion}, version);

  /// What the app calls itself: "Brave", "NewPipe".
  String get name => appName ?? tile;
}

/// The apps OpenDash offers, by package: from the signed list it publishes,
/// else the copy built in. Android Settings and the stock dashboard are
/// system apps, never listed as installed on top, so they are left out.
Map<String, KnownApp> get knownApps => CompanionCatalog.byPackage;

/// What to call [pkg] to a rider: the app's name, or the package itself.
String appLabel(String pkg) => knownApps[pkg]?.name ?? pkg;

/// Whether an app OpenDash offers is signed by its developer.
enum SignerCheck {
  /// Signed with its developer's key.
  genuine,

  /// Signed with another key: a copy under the same package name.
  mismatch,

  /// Its signature couldn't be read.
  unchecked,
}

/// [certs]: the installed app's certificate digests, null when unread.
SignerCheck checkSigner(KnownApp app, List<String>? certs) {
  if (certs == null || app.signer.isEmpty) return SignerCheck.unchecked;
  return certs.any((c) => c.toLowerCase() == app.signer)
      ? SignerCheck.genuine
      : SignerCheck.mismatch;
}
