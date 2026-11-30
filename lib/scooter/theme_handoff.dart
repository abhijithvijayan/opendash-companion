import 'dart:convert';

import '../adb/adb.dart';
import 'ids.dart';
import 'inbox_handoff.dart';
import 'operations.dart';

class DashTheme {
  const DashTheme(this.id, this.name, this.blurb, this.preview);
  final String id;
  final String name;
  final String blurb;
  final String preview;
}

/// OpenDash's themes, by the ids it registers them under. New installs start
/// on Classic; Apex is offered, not imposed.
const kThemes = [
  DashTheme('classic', 'Classic', 'Minimal, the dashboard you know', 'assets/themes/classic.png'),
  DashTheme('apex', 'Apex', 'Bold, segmented, orange; light by day', 'assets/themes/apex.png'),
];
const kDefaultTheme = 'classic';

bool _known(Object? id) => kThemes.any((t) => t.id == id);

/// The theme an installed OpenDash says it uses (in its answer for this app),
/// when it is one this app knows.
String? themeInUse(ScooterStatus s) {
  final payload = s.accepts?.usage?['payload'];
  final theme = payload is Map ? payload['theme'] : null;
  return _known(theme) ? theme as String : null;
}

/// The theme to show as chosen: the rider's pick, else the one in use, else
/// Classic.
String themeShown(ScooterStatus s, String? picked) => picked ?? themeInUse(s) ?? kDefaultTheme;

/// What to hand OpenDash with an install, or null for nothing. A first
/// install always gets the pick: the rider has seen both themes here, so
/// OpenDash need not offer them again. An update gets only a theme the rider
/// changed here, so one chosen on the scooter is never reset by an update
/// nobody looked at the theme for.
String? themeToSend(ScooterStatus s, String? picked) {
  if (!s.openDashInstalled) return picked ?? kDefaultTheme;
  if (picked == null || picked == themeInUse(s)) return null;
  return picked;
}

String themePayload(String theme) => jsonEncode({'v': 1, 'theme': theme, 'from': 'companion'});

/// Leaves [theme] in OpenDash's inbox (`inboxHandoffStep`).
HandoffStep themeHandoffStep(
  Adb adb,
  String theme, {
  required bool inboxThere,
  Duration poll = const Duration(seconds: 2),
  int tries = 20,
}) => inboxHandoffStep(
  adb,
  id: 'theme',
  title: 'Set the dashboard theme',
  file: 'theme-pending.json',
  payload: themePayload(theme),
  warning: "Couldn't set the theme. Pick ${_name(theme)} on the scooter in Settings, Display.",
  inboxThere: inboxThere,
  poll: poll,
  tries: tries,
);

String _name(String id) => kThemes.firstWhere((t) => t.id == id, orElse: () => kThemes.first).name;

/// For an installed OpenDash: stop it, leave [theme], start it again, so it
/// reads the theme as it starts. Here a failed write is a failure.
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
