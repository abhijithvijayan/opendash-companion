import '../releases/release.dart';
import 'catalog_format.dart' show versionNewer;
import 'ids.dart';
import 'known_apps.dart';
import 'operations.dart';
import 'projection_setup.dart';

// What the Apps tab shows, worked out from the catalogue, what the scooter
// has and the releases found. Every rule is here; the screen only lays it
// out.

/// One catalogue app as the Apps tab shows it.
class CatalogApp {
  CatalogApp(this.entry) : installable = installableApp(entry, hidden: true);

  final Map<String, Object?> entry;

  /// How to get it from this phone; null when OpenDash fetches it itself
  /// from a place this app can't read (Codeberg).
  final ProjectionApp? installable;

  String get id => entry['id']! as String;

  /// What the app calls itself ("OpenAuto", "Firefox Focus").
  String get name => _text(entry['appName']) ?? _text(entry['name']) ?? id;

  /// What OpenDash's tile calls it ("Android Auto", "Browser").
  String get tile => _text(entry['name']) ?? name;
  String get package => entry['package']! as String;
  String get description => _text(entry['description']) ?? '';
  String get license => _text(entry['license']) ?? '';
  String get icon => _text(entry['icon']) ?? '';

  /// The catalogue id of the app that took this one's place; '' for none.
  String get replacedBy => _text(entry['replacedBy']) ?? '';

  /// A page for the rider's phone on how to get it, for an app OpenDash
  /// lists but does not distribute: only an https address.
  String? get howTo {
    final h = _text(entry['howTo']);
    return h != null && h.startsWith('https://') ? h : null;
  }

  /// Signed with OpenDash's own release key: made by the developer behind it.
  bool get fromOpenDash => '${entry['signer'] ?? ''}'.toLowerCase().replaceAll(':', '') == kOpenDashCertSha256.toLowerCase();

  /// What the row's button does.
  AppAction get action => installable != null
      ? AppAction.install
      : howTo != null
      ? AppAction.howTo
      : AppAction.inOpenDash;

  static String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
}

enum AppAction {
  /// Downloaded, checked and installed from this phone.
  install,

  /// Not distributed by OpenDash: a page says how to get it.
  howTo,

  /// OpenDash fetches it from where this phone can't: installed from Apps
  /// on the scooter.
  inOpenDash,
}

/// An installed catalogue app with a newer release.
class AppUpdate {
  const AppUpdate({required this.app, required this.from, required this.release});
  final CatalogApp app;
  final String from;
  final Release release;

  /// The first line of the release's notes, when it has any.
  String? get whatsNew => whatsNewLine(release.notes);
}

/// Why an installed app needs the rider.
enum NeedsKind {
  /// On OpenDash's list of apps it warns about.
  flagged,

  /// Under a listed app's (or OpenDash's) name, signed by someone else.
  untrusted,

  /// Pulled from the catalogue: OpenDash asks riders to remove it.
  revoked,

  /// The catalogue names another app that took its place.
  replaced,
}

class NeedsYou {
  const NeedsYou(this.app, this.kind, {this.by});
  final OtherApp app;
  final NeedsKind kind;

  /// The name of the app that replaces it ([NeedsKind.replaced]).
  final String? by;

  bool get notTrusted => kind != NeedsKind.replaced;
}

class AppsSections {
  const AppsSections({
    this.offers = true,
    this.connected = false,
    this.fromOpenDash = const [],
    this.more = const [],
    this.updates = const [],
    this.needsYou = const [],
    this.onScooter = const [],
  });

  /// Whether this build may offer the catalogue's apps.
  final bool offers;

  /// What the scooter has is known.
  final bool connected;

  /// Not on the scooter: the catalogue apps signed with OpenDash's key, then
  /// the rest.
  final List<CatalogApp> fromOpenDash;
  final List<CatalogApp> more;
  final List<AppUpdate> updates;
  final List<NeedsYou> needsYou;

  /// The scooter's other apps that need nothing, OpenDash's own first.
  final List<OtherApp> onScooter;

  /// Some of them still have their signer to be read: what is known of
  /// those can change.
  bool get checking => [...onScooter, for (final n in needsYou) n.app].any((a) => a.checking);

  int get installed => needsYou.length + onScooter.length;
  int get notTrusted => needsYou.where((n) => n.notTrusted).length;
}

/// Ours, never removed on their own: the helper and OpenDash Link go with
/// OpenDash.
bool removable(OtherApp a) =>
    !a.isOpenDash && !a.isHelper && a.package != kLinkEnginePackage && a.package != kOpenDashPackage && !isStockPackage(a.package);

/// The sections for the catalogue's [offered] entries (those OpenDash shows
/// this rider), its [entries] by package (hidden ones too), the scooter's
/// [installed] apps (null while not known) and the releases [found] by id.
AppsSections buildAppsSections({
  required List<Map<String, Object?>> offered,
  required Map<String, Map<String, Object?>> entries,
  required List<OtherApp>? installed,
  required Map<String, Release> found,
  required bool offers,
}) {
  final apps = [for (final a in installed ?? const <OtherApp>[]) if (!a.isOpenDash) a];
  final byId = {for (final e in entries.values) e['id']: e};
  final needs = <NeedsYou>[];
  final rest = <OtherApp>[];
  for (final a in apps) {
    final known = knownApps[a.package];
    final entry = entries[a.package];
    final by = entry?['replacedBy'];
    final replacing = by is String && by.isNotEmpty ? byId[by] : null;
    if (a.flag != null) {
      needs.add(NeedsYou(a, NeedsKind.flagged));
    } else if (a.signer == SignerCheck.mismatch) {
      needs.add(NeedsYou(a, NeedsKind.untrusted));
    } else if (known != null && known.revoked) {
      needs.add(NeedsYou(a, NeedsKind.revoked));
    } else if (replacing != null && !a.checking) {
      needs.add(NeedsYou(a, NeedsKind.replaced, by: CatalogApp(replacing).name));
    } else {
      rest.add(a);
    }
  }
  // OpenDash's own, then the ones it offers, then the ones it knows nothing
  // of; in list order within each.
  final onScooter = [
    for (final s in [AppStanding.openDash, AppStanding.listed, AppStanding.unchecked])
      ...rest.where((a) => a.standing == s),
  ];
  final updates = <AppUpdate>[];
  if (offers) {
    for (final a in onScooter) {
      final entry = entries[a.package];
      final from = a.versionName;
      // Only a copy signed by someone else is passed over (Android would
      // refuse it); one whose signer couldn't be read is offered, as the
      // download is held to the developer's key all the same.
      // One still being checked waits for that.
      if (entry == null || from == null || a.checking || a.signer == SignerCheck.mismatch) continue;
      final app = CatalogApp(entry);
      final r = found[app.id];
      if (app.installable == null || r == null || !versionNewer(r.version, from)) continue;
      updates.add(AppUpdate(app: app, from: from, release: r));
    }
  }
  final have = {for (final a in installed ?? const <OtherApp>[]) a.package};
  final fromOpenDash = <CatalogApp>[], more = <CatalogApp>[];
  if (offers) {
    for (final e in offered) {
      final pkg = e['package'];
      if (pkg is! String || have.contains(pkg) || pkg == kLinkEnginePackage || pkg == kOpenDashPackage) continue;
      final app = CatalogApp(e);
      // Listed for a rider who has it, never offered: no source, no guide.
      if (app.action == AppAction.inOpenDash && '${e['releaseUrl'] ?? ''}'.isEmpty) continue;
      (app.fromOpenDash ? fromOpenDash : more).add(app);
    }
  }
  return AppsSections(
    offers: offers,
    connected: installed != null,
    fromOpenDash: fromOpenDash,
    more: more,
    updates: updates,
    needsYou: needs,
    onScooter: onScooter,
  );
}

/// The first line of release [notes] worth showing as "what's new": no
/// heading, no list mark, no link markup, at most [max] characters; null
/// when there is none.
String? whatsNewLine(String notes, {int max = 80}) {
  for (var line in notes.split('\n')) {
    line = line.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('<') || line.startsWith('---')) continue;
    line = line
        .replaceFirst(RegExp(r'^([-*+]|\d+\.)\s+'), '')
        .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
        .replaceAll(RegExp(r'[*_`]'), '')
        .trim();
    if (line.isEmpty || line.startsWith('http') || line.toLowerCase().startsWith('full changelog')) continue;
    return line.length <= max ? line : '${line.substring(0, max - 1).trimRight()}…';
  }
  return null;
}

/// A download's size as riders read it: "11 MB"; null when unknown.
String? sizeText(int bytes) {
  if (bytes <= 0) return null;
  final mb = bytes / 1000000;
  return mb < 1 ? 'Under 1 MB' : '${mb.round()} MB';
}

/// The app's log line for one app of an install or update: its catalogue id
/// and how it ended, never another app's package.
String describeAppsOutcome(String verb, String id, Operation op) {
  final install = op.steps.where((s) => s.id == 'install-$id').firstOrNull;
  final download = op.steps.where((s) => s.id == 'download-$id').firstOrNull;
  final failed = [download, install].any((s) => s != null && (s.state == StepState.failed || s.state == StepState.warning));
  final outcome = install?.state == StepState.done
      ? 'ok'
      : op.cancelled
      ? 'stopped'
      : failed
      ? 'failed${download?.state == StepState.failed || download?.state == StepState.warning ? ' at download' : ''}'
      : 'not run';
  return 'apps: $verb $id $outcome';
}

/// What a removal is logged as: the catalogue id, the flagged id, or only
/// that it was not a listed app.
String removalLabel(OtherApp a, Map<String, Map<String, Object?>> entries) {
  final id = entries[a.package]?['id'];
  if (id is String) return id;
  final flag = a.flag?['id'];
  if (flag is String) return 'flagged $flag';
  return 'an unlisted app';
}
