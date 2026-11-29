import 'dart:convert';
import 'dart:io';

import '../adb/adb.dart';
import 'ids.dart';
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

const _pending = '$kOpenDashInbox/theme-pending.json';
const _accepts = '$kOpenDashInbox/accepts.json';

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

/// Leaves [theme] in OpenDash's inbox. [inboxThere]: OpenDash has run and
/// answered this app (`accepts.json`), so the step goes before the start and
/// OpenDash reads it as it starts. Otherwise (a first install) it goes after
/// the start and waits for OpenDash to make the folder: one the shell makes
/// under Android/data can be one OpenDash can't use. Never fails an install.
ThemeStep themeHandoffStep(
  Adb adb,
  String theme, {
  required bool inboxThere,
  Duration poll = const Duration(seconds: 2),
  int tries = 20,
}) => (
  beforeLaunch: inboxThere,
  theme: theme,
  step: (
    OpStep('theme', 'Set the dashboard theme'),
    (step, changed) async {
      try {
        if (!inboxThere) {
          var there = false;
          for (var i = 0; i < tries && !there; i++) {
            if (step.cancelled) throw const StepError('Stopped.');
            there = (await adb.shell('[ -f $_accepts ]')).exitCode == 0;
            if (!there) await Future<void>.delayed(poll);
          }
          if (!there) throw StateError('OpenDash made no folder');
        }
        await _stage(adb, theme);
      } on StepError {
        rethrow;
      } catch (_) {
        throw StepWarning(
          "Couldn't set the theme. Pick ${_name(theme)} on the scooter in Settings, Display.",
        );
      }
    },
  ),
);

String _name(String id) => kThemes.firstWhere((t) => t.id == id, orElse: () => kThemes.first).name;

Future<void> _stage(Adb adb, String theme) async {
  final dir = await Directory.systemTemp.createTemp('opendash-theme-');
  try {
    final local = File('${dir.path}/theme-pending.json');
    await local.writeAsString(themePayload(theme));
    await adb.push(local.path, '$_pending.part');
    if ((await adb.shell('mv $_pending.part $_pending')).exitCode != 0) {
      await adb.shell('rm -f $_pending.part');
      throw StateError('the scooter refused the move');
    }
  } finally {
    await dir.delete(recursive: true).catchError((_) => dir);
  }
}

/// For an installed OpenDash: stop it, leave [theme], start it again, so it
/// reads the theme as it starts. Here a failed write is a failure.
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
    launchStep(adb, viaHome: viaHome),
  ]);
}
