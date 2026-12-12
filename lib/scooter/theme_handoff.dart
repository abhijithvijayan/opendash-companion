import 'dart:convert';

import '../adb/adb.dart';
import 'catalog.dart';
import 'catalog_format.dart';
import 'ids.dart';
import 'inbox_handoff.dart';
import 'operations.dart';

/// A theme OpenDash offers, as the catalogue has it.
class DashTheme {
  const DashTheme(this.id, this.name, [this.blurb]);
  DashTheme.fromEntry(Map<String, Object?> e) : this(e['id']! as String, e['name']! as String, e['blurb'] as String?);
  final String id;
  final String name;
  final String? blurb;
}

/// New installs start on Classic; the others are offered, not imposed.
const kDefaultTheme = 'classic';

/// [id]'s entry in the catalogue in use, whatever its state; null for one
/// it doesn't list, or lists on a channel no build knows.
Map<String, Object?>? _entry(Object? id) {
  for (final e in CompanionCatalog.themes) {
    if (e['id'] == id) return e;
  }
  return null;
}

/// What the catalogue calls [id]; the id itself for one it doesn't list.
String themeName(String id) => _entry(id)?['name'] as String? ?? id;

/// Whether [id] may be handed to OpenDash build [build] for a rider on the
/// beta channel or not ([beta]): listed, not withdrawn, on their channel,
/// and not for a newer OpenDash.
bool themeOffered(String id, {required bool beta, required int build}) {
  final e = _entry(id);
  return e != null && visibleOn(e, beta: beta, build: build);
}

/// The themes to pick from: those offered ([themeOffered]), with the one
/// the scooter uses always among them, in the catalogue's order.
List<DashTheme> themesOffered(ScooterStatus s, {required bool beta, required int build}) {
  final inUse = themeInUse(s);
  return [
    for (final e in CompanionCatalog.themes)
      if (e['id'] == inUse || visibleOn(e, beta: beta, build: build)) DashTheme.fromEntry(e),
  ];
}

/// The theme an installed OpenDash says it uses (in its answer for this app),
/// when it is one the catalogue lists.
String? themeInUse(ScooterStatus s) {
  final theme = themeReported(s);
  return _entry(theme) == null ? null : theme;
}

/// The theme an installed OpenDash says it uses, whether or not the
/// catalogue lists it (one of the rider's own, a photo, a file).
String? themeReported(ScooterStatus s) {
  final payload = s.accepts?.usage?['payload'];
  final theme = payload is Map ? payload['theme'] : null;
  return theme is String && theme.isNotEmpty ? theme : null;
}

/// The theme to show as chosen: the rider's pick, else the one in use, else
/// Classic.
String themeShown(ScooterStatus s, String? picked) => picked ?? themeInUse(s) ?? kDefaultTheme;

/// [picked] while it can still be had: on offer to [beta] on [build], or
/// the theme in use. Null otherwise, as if nothing were picked.
String? themeKept(ScooterStatus s, String? picked, {required bool beta, required int build}) =>
    picked != null && (picked == themeInUse(s) || themeOffered(picked, beta: beta, build: build)) ? picked : null;

/// What to hand OpenDash build [build] with an install, or null for
/// nothing. A first install always gets the pick: the rider has seen the
/// themes here, so OpenDash need not offer them again. An update gets only
/// a theme the rider changed here, so one chosen on the scooter is never
/// reset by an update nobody looked at the theme for. A pick no longer on
/// offer to [beta] on [build] (withdrawn, another channel, a newer
/// OpenDash) is never sent.
String? themeToSend(ScooterStatus s, String? picked, {required bool beta, required int build}) {
  picked = themeKept(s, picked, beta: beta, build: build);
  if (!s.openDashInstalled) return picked ?? kDefaultTheme;
  if (picked == null || picked == themeInUse(s)) return null;
  return picked;
}

String themePayload(String theme) => jsonEncode({'v': 1, 'theme': theme, 'from': 'companion'});

/// Leaves [theme] in OpenDash's inbox (`inboxHandoffStep`). Nothing here
/// checks [theme]: callers send only one [themeOffered] on the channel
/// OpenDash will be on when it reads it, the one the scooter is on unless a
/// channel step goes with it. OpenDash refuses any other.
HandoffStep themeHandoffStep(
  Adb adb,
  String theme, {
  required bool inboxThere,
  Duration poll = kInboxPoll,
  int tries = kInboxTries,
}) => inboxHandoffStep(
  adb,
  id: 'theme',
  title: 'Set the dashboard theme',
  file: 'theme-pending.json',
  payload: themePayload(theme),
  warning: "Couldn't set the theme. Pick ${themeName(theme)} on the scooter in Settings, Display.",
  inboxThere: inboxThere,
  poll: poll,
  tries: tries,
);

/// For an installed OpenDash: stop it, leave [theme], start it again, so it
/// reads the theme as it starts. Here a failed write is a failure. No
/// channel goes with it, so callers send only a theme [themeOffered] on the
/// scooter's own channel (`accepts.beta`), not the one picked here.
///
/// Stopped once: as the home app OpenDash may be started again by Android
/// right after the stop, before the file is there. That run looks in the
/// inbox every few seconds and takes it; a second stop would kill it as it
/// reads (and it removes the file before acting on it).
Operation themeOps(Adb adb, String theme, {required bool viaHome}) {
  final (step, action) = themeHandoffStep(adb, theme, inboxThere: true).step;
  return Operation('Setting the dashboard theme', [
    (OpStep('stop', 'Stop OpenDash'), shellStep(adb, 'am force-stop $kOpenDashPackage')),
    (
      step,
      (s, changed) async {
        try {
          await action(s, changed);
        } on StepWarning catch (w) {
          throw StepError(w.message);
        }
      },
    ),
    launchStep(adb, viaHome: viaHome, stop: false),
  ]);
}
