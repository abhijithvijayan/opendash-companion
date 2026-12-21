import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/releases/notify.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

const _scooter = {
  'pm path com.olaelectric.hmiclient': 'package:/system/priv-app/HMIClient/HMIClient.apk',
  'dumpsys package in.abhijithvijayan.opendash': 'versionCode=2041\nversionName=0.2.1\n',
};

Future<(ProviderContainer, List<UpdateNote>)> _make({int notified = 0}) async {
  SharedPreferences.setMockInitialValues({'last_notified_opendash': notified});
  final cleared = <UpdateNote>[];
  final c = ProviderContainer(overrides: [
    prefsProvider.overrideWithValue(Prefs(await SharedPreferences.getInstance())),
    adbProvider.overrideWithValue(FakeAdb(answers: _scooter)),
    pauseProvider.overrideWithValue((_) async {}),
    clearUpdateNoteProvider.overrideWithValue((n) async => cleared.add(n)),
  ]);
  addTearDown(c.dispose);
  return (c, cleared);
}

Operation _op({bool fails = false, bool update = true}) => Operation(
      'Sending OpenDash 0.2.2 to the scooter',
      [(OpStep('send', 'Send it to the scooter'), (_, _) async => fails ? throw StateError('no') : null)],
      remindsOfUpdates: update,
    );

void main() {
  test('the update a notification is about is read from its title', () {
    expect(updateNoteOf('OpenDash 0.6.0-beta.39 is available'), UpdateNote.openDash);
    expect(updateNoteOf('OpenDash 0.6.0 is ready for your scooter'), UpdateNote.openDash);
    expect(updateNoteOf('OpenDash 0.6.0 is on your scooter'), UpdateNote.openDash);
    expect(updateNoteOf('OpenDash Companion 0.5.5-beta.3 is available'), UpdateNote.companion);
    expect(updateNoteOf('New in OpenDash: Maps is available'), isNull);
    expect(updateNoteOf('A new version of Dusk'), isNull);
    expect(updateNoteOf(null), isNull);
  });

  test('a notification is spent once the build it told of is running', () {
    List<UpdateNote> spent({int? od, int odTold = 0, int co = 0, int coTold = 0}) =>
        spentUpdateNotes(openDashBuild: od, lastNotifiedOpenDash: odTold, companionBuild: co, lastNotifiedCompanion: coTold);
    expect(spent(od: 60039, odTold: 60039), [UpdateNote.openDash]);
    expect(spent(od: 60038, odTold: 60039), isEmpty, reason: 'still to be installed');
    expect(spent(od: null, odTold: 60039), isEmpty, reason: 'a copy signed by another key says nothing');
    expect(spent(co: 50503, coTold: 50503), [UpdateNote.companion]);
    expect(spent(co: 50502, coTold: 50503), isEmpty);
    expect(spent(co: 0, coTold: 0), isEmpty, reason: 'a dev build');
  });

  test('a status read that shows the notified build running takes its notification away', () async {
    final (c, cleared) = await _make(notified: 2041);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(cleared, [UpdateNote.openDash]);
  });

  test('a scooter still behind the notified build keeps the notification', () async {
    final (c, cleared) = await _make(notified: 2050);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(cleared, isEmpty);
  });

  test('a build sent to the scooter takes the notification that asked for it away', () async {
    final (c, cleared) = await _make(notified: 2050);
    await c.read(operationProvider.notifier).start(_op());
    expect(cleared, [UpdateNote.openDash]);
  });

  test('a send that failed, or other work, leaves it', () async {
    final (c, cleared) = await _make(notified: 2050);
    await c.read(operationProvider.notifier).start(_op(fails: true));
    await c.read(operationProvider.notifier).start(_op(update: false));
    expect(cleared, isEmpty);
  });
}
