import '../adb/adb.dart';
import 'app_install.dart' show validPackageName;

// After the rider installs an app, the permissions it asks for can be
// allowed from here, so nobody has to meet Android's prompts on the
// scooter's screen. Only on the rider's say, and only these: background
// location, SMS, call log, calendar and body sensors are left for the app to
// ask, and drawing over other apps is never offered, as it could cover the
// dashboard's warnings.

class GrantGroup {
  const GrantGroup(this.name, this.permissions);
  final String name;
  final List<String> permissions;
}

const kGrantGroups = [
  GrantGroup('Location', ['android.permission.ACCESS_FINE_LOCATION', 'android.permission.ACCESS_COARSE_LOCATION']),
  GrantGroup('Microphone', ['android.permission.RECORD_AUDIO']),
  GrantGroup('Camera', ['android.permission.CAMERA']),
  GrantGroup('Phone calls', [
    'android.permission.READ_PHONE_STATE',
    'android.permission.CALL_PHONE',
    'android.permission.READ_PHONE_NUMBERS',
    'android.permission.ANSWER_PHONE_CALLS',
  ]),
  GrantGroup('Contacts', ['android.permission.READ_CONTACTS']),
  GrantGroup('Nearby devices', [
    'android.permission.BLUETOOTH_CONNECT',
    'android.permission.BLUETOOTH_SCAN',
    'android.permission.NEARBY_WIFI_DEVICES',
  ]),
  GrantGroup('Notifications', ['android.permission.POST_NOTIFICATIONS']),
  GrantGroup('Music, photos and files', [
    'android.permission.READ_EXTERNAL_STORAGE',
    'android.permission.WRITE_EXTERNAL_STORAGE',
    'android.permission.READ_MEDIA_AUDIO',
    'android.permission.READ_MEDIA_IMAGES',
    'android.permission.READ_MEDIA_VIDEO',
  ]),
];

final _perm = RegExp(r'^\s+(android\.permission\.[A-Z_]+)\b');

/// The permissions under `requested permissions:` in `dumpsys package`.
Set<String> parseRequested(String dumpsys) {
  final out = <String>{};
  var inBlock = false;
  for (final line in dumpsys.split('\n')) {
    if (line.trim() == 'requested permissions:') {
      inBlock = true;
      continue;
    }
    if (!inBlock) continue;
    final m = _perm.firstMatch(line);
    if (m == null) {
      inBlock = false;
      continue;
    }
    out.add(m.group(1)!);
  }
  return out;
}

/// Every permission `dumpsys package` shows as `granted=true`.
Set<String> parseGranted(String dumpsys) => {
  for (final m in RegExp(r'(android\.permission\.[A-Z_]+): granted=true').allMatches(dumpsys)) m.group(1)!,
};

/// The groups the app asks for and doesn't have yet, each with only the
/// permissions it asks for and lacks.
List<GrantGroup> ungrantedGroups(String dumpsys) {
  final wanted = parseRequested(dumpsys).difference(parseGranted(dumpsys));
  return [
    for (final g in kGrantGroups)
      if (g.permissions.any(wanted.contains)) GrantGroup(g.name, [for (final p in g.permissions) if (wanted.contains(p)) p]),
  ];
}

/// What [pkg] asks for and lacks; empty for a name that isn't a package's.
Future<List<GrantGroup>> readUngranted(Adb adb, String pkg) async {
  if (!validPackageName(pkg)) return const [];
  return ungrantedGroups((await adb.shell('dumpsys package $pkg')).output);
}

/// Allows [groups] for [pkg], then reads back which took: a group counts as
/// allowed once none of its permissions is still missing.
Future<({List<String> allowed, List<String> refused})> grantGroups(Adb adb, String pkg, List<GrantGroup> groups) async {
  if (!validPackageName(pkg)) return (allowed: const <String>[], refused: [for (final g in groups) g.name]);
  final known = {for (final g in kGrantGroups) ...g.permissions};
  for (final g in groups) {
    for (final p in g.permissions) {
      if (known.contains(p)) await adb.shell('pm grant $pkg $p');
    }
  }
  final still = {for (final g in await readUngranted(adb, pkg)) g.name};
  return (
    allowed: [for (final g in groups) if (!still.contains(g.name)) g.name],
    refused: [for (final g in groups) if (still.contains(g.name)) g.name],
  );
}

/// "A", "A and B", "A, B and C".
String namesList(List<String> names) =>
    names.length <= 1 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
