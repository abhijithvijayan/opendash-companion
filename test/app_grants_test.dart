import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/app_grants.dart';

import 'fake_adb.dart';

/// `dumpsys package` on Android 10, shortened.
String dumpsys({Set<String> granted = const {}}) => '''
Packages:
  Package [com.example.app] (5c1e2a0):
    userId=10123
    versionCode=7 minSdk=21 targetSdk=29
    versionName=1.0
    requested permissions:
      android.permission.INTERNET
      android.permission.ACCESS_FINE_LOCATION
      android.permission.ACCESS_COARSE_LOCATION
      android.permission.RECORD_AUDIO
      android.permission.SYSTEM_ALERT_WINDOW
      android.permission.READ_SMS
      android.permission.ACCESS_BACKGROUND_LOCATION
      android.permission.POST_NOTIFICATIONS: restricted=true
    install permissions:
      android.permission.INTERNET: granted=true
    User 0: ceDataInode=1 installed=true hidden=false suspended=false stopped=true
      gids=[3003]
      runtime permissions:
${[for (final p in ['ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION', 'RECORD_AUDIO', 'READ_SMS']) '        android.permission.$p: granted=${granted.contains(p)}, flags=[ USER_SENSITIVE_WHEN_GRANTED ]'].join('\n')}
''';

void main() {
  test('requested permissions are read from their block only', () {
    expect(parseRequested(dumpsys()), {
      'android.permission.INTERNET',
      'android.permission.ACCESS_FINE_LOCATION',
      'android.permission.ACCESS_COARSE_LOCATION',
      'android.permission.RECORD_AUDIO',
      'android.permission.SYSTEM_ALERT_WINDOW',
      'android.permission.READ_SMS',
      'android.permission.ACCESS_BACKGROUND_LOCATION',
      'android.permission.POST_NOTIFICATIONS',
    });
  });

  test('offered: what it asks for and lacks, by group; never overlay, SMS or background location', () {
    final g = ungrantedGroups(dumpsys());
    expect([for (final x in g) x.name], ['Location', 'Microphone', 'Notifications']);
    expect(g.first.permissions, ['android.permission.ACCESS_FINE_LOCATION', 'android.permission.ACCESS_COARSE_LOCATION']);
    final all = {for (final x in kGrantGroups) ...x.permissions};
    for (final p in ['SYSTEM_ALERT_WINDOW', 'READ_SMS', 'ACCESS_BACKGROUND_LOCATION']) {
      expect(all, isNot(contains('android.permission.$p')));
    }
  });

  test('a group already allowed is not offered', () {
    final g = ungrantedGroups(dumpsys(granted: {'ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION'}));
    expect([for (final x in g) x.name], ['Microphone', 'Notifications']);
  });

  test('an app that asks for nothing offered gets no question', () {
    expect(ungrantedGroups('    requested permissions:\n      android.permission.INTERNET\n'), isEmpty);
    expect(ungrantedGroups(''), isEmpty);
  });

  test('grants only the chosen groups, and says which Android refused', () async {
    final granted = <String>{};
    final adb = FakeAdb(onShell: (cmd) {
      final m = RegExp(r'^pm grant com\.example\.app android\.permission\.(\w+)$').firstMatch(cmd);
      // Android refuses notifications on this scooter (Android 10 has none).
      if (m != null && m.group(1) != 'POST_NOTIFICATIONS') granted.add(m.group(1)!);
      if (cmd == 'dumpsys package com.example.app') return ShellReply(output: dumpsys(granted: granted), exitCode: 0);
      return null;
    });
    final groups = await readUngranted(adb, 'com.example.app');
    final r = await grantGroups(adb, 'com.example.app', [groups[0], groups[2]]);
    expect(r.allowed, ['Location']);
    expect(r.refused, ['Notifications']);
    expect(adb.log.where((c) => c.startsWith('pm grant')), [
      'pm grant com.example.app android.permission.ACCESS_FINE_LOCATION',
      'pm grant com.example.app android.permission.ACCESS_COARSE_LOCATION',
      'pm grant com.example.app android.permission.POST_NOTIFICATIONS',
    ]);
  });

  test('nothing goes into a shell line for a name that is not a package', () async {
    final adb = FakeAdb();
    expect(await readUngranted(adb, 'x; reboot'), isEmpty);
    final r = await grantGroups(adb, 'x; reboot', [kGrantGroups.first]);
    expect(r.refused, ['Location']);
    expect(adb.log, isEmpty);
  });

  test('a grant outside the list is never sent', () async {
    final adb = FakeAdb();
    await grantGroups(adb, 'com.example.app', [const GrantGroup('Location', ['android.permission.SYSTEM_ALERT_WINDOW'])]);
    expect(adb.log.where((c) => c.startsWith('pm grant')), isEmpty);
  });

  test('names read as a sentence', () {
    expect(namesList(['A']), 'A');
    expect(namesList(['A', 'B']), 'A and B');
    expect(namesList(['A', 'B', 'C']), 'A, B and C');
  });
}
