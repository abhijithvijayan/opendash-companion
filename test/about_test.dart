import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opendash_companion/licenses.dart';
import 'package:opendash_companion/ui/about_screen.dart';

void main() {
  test('version label', () {
    expect(versionLabel(version: '', build: 0), 'Development build');
    expect(versionLabel(version: '0.1.0', build: 42), 'v0.1.0 · build 42');
    expect(versionLabel(version: '', build: 42), 'Build 42');
  });

  testWidgets('About credits the author and the libraries', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Prefs(await SharedPreferences.getInstance());
    await tester.pumpWidget(ProviderScope(
      overrides: [prefsProvider.overrideWithValue(prefs)],
      child: const MaterialApp(home: AboutScreen()),
    ));
    expect(find.text('Development build'), findsOneWidget);
    expect(find.textContaining('one anonymous install report'), findsOneWidget);
    expect(find.textContaining('collects nothing'), findsNothing);
    for (final key in [
      'about-repo',
      'about-issues-companion',
      'about-opendash',
      'about-issues-opendash',
      'about-licenses',
      'about-author',
    ]) {
      await tester.scrollUntilVisible(find.byKey(ValueKey(key)), 200);
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    expect(find.text('abhijithvijayan'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Kadb'), -200);
    expect(find.text('Kadb'), findsOneWidget);
    expect(find.text('Archivo'), findsOneWidget);
  });

  testWidgets('notification permission is requested only when turning on alerts', (t) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return false;
    });
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(ProviderScope(
      overrides: [prefsProvider.overrideWithValue(Prefs(await SharedPreferences.getInstance()))],
      child: const MaterialApp(home: AboutScreen()),
    ));
    final toggle = find.byKey(const ValueKey('about-notify-updates'));
    await t.scrollUntilVisible(toggle, 120);
    await t.pumpAndSettle();
    expect(t.widget<SwitchListTile>(toggle).value, isFalse);
    expect(calls, contains('areNotificationsEnabled'));
    expect(calls, isNot(contains('requestNotificationsPermission')));
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(calls.where((m) => m == 'requestNotificationsPermission'), hasLength(1));
    expect(t.widget<SwitchListTile>(toggle).value, isFalse);
  });

  testWidgets('sending in the background is on by default and turns off', (t) async {
    t.view.physicalSize = const Size(1080, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = Prefs(await SharedPreferences.getInstance());
    await t.pumpWidget(ProviderScope(
      overrides: [prefsProvider.overrideWithValue(prefs)],
      child: const MaterialApp(home: AboutScreen()),
    ));
    final toggle = find.byKey(const ValueKey('about-send-in-background'));
    expect(t.widget<SwitchListTile>(toggle).value, isTrue);
    expect(find.textContaining("OpenDash's automatic updates are on"), findsOneWidget);
    await t.tap(toggle);
    await t.pump();
    expect(t.widget<SwitchListTile>(toggle).value, isFalse);
    expect(prefs.sendInBackground, isFalse);
  });

  testWidgets('the licence page lists the Android libraries and the fonts', (tester) async {
    registerLicenses();
    final names = <String>{};
    await tester.runAsync(() async {
      await for (final e in LicenseRegistry.licenses) {
        names.addAll(e.packages);
      }
    });
    expect(names, containsAll(['Archivo', 'Barlow Condensed', 'Chakra Petch', 'Kadb', 'Bouncy Castle', 'spake2-java', 'curve25519-elisabeth']));
  });
}
