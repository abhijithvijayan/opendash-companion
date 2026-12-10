import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/state/prefs.dart';

import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

final _withOpenDash = {
  'pm path com.olaelectric.hmiclient': 'package:/stock.apk',
  'dumpsys package in.abhijithvijayan.opendash':
      'versionCode=60000\nversionName=0.6.0\n',
  'cat $kOpenDashInbox/accepts.json': jsonEncode({
    'v': 1,
    'auto': false,
    'installed': 60000,
    'skipped': 0,
    'usage': {
      'payload': {'theme': 'classic'},
    },
  }),
};

void main() {
  tearDown(CompanionCatalog.resetForTest);

  testWidgets('Themes is a second tab with previews and wallpaper tools', (
    t,
  ) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion});

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Find my scooter'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('tab-themes')));
    await t.pumpAndSettle();

    expect(find.text('Choose a dashboard theme'), findsOneWidget);
    expect(find.byKey(const ValueKey('theme-classic')), findsOneWidget);
    expect(find.byType(Image), findsWidgets);
    expect(find.byKey(const ValueKey('themes-connect')), findsOneWidget);

    final makeOwn = find.byKey(const ValueKey('make-own'));
    await t.scrollUntilVisible(
      makeOwn,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('BETA'), findsOneWidget);
    await t.tap(makeOwn);
    await t.pumpAndSettle();
    expect(find.text('Create a wallpaper theme'), findsOneWidget);
    expect(find.text('EARLY ACCESS'), findsOneWidget);
    expect(
      find.textContaining('Photo First uses a compact custom layout'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('pick-picture')), findsOneWidget);
  });

  testWidgets(
    'a theme choice survives connecting and opens the existing scooter controls',
    (t) async {
      await pumpApp(
        t,
        prefs: {
          'ack_version': kAckVersion,
          'recents': jsonEncode([
            {'host': '10.1.1.5', 'build': 60000},
          ]),
        },
        adb: FakeAdb(answers: _withOpenDash),
      );

      await t.tap(find.byKey(const ValueKey('tab-themes')));
      await t.pumpAndSettle();
      final apex = find.byKey(const ValueKey('theme-apex'));
      await t.ensureVisible(apex);
      await t.tap(apex);
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('themes-connect')));
      await t.pumpAndSettle();
      expect(find.text('Connect to your scooter'), findsOneWidget);
      await t.enterText(find.byType(TextField), '10.1.1.5');
      await t.tap(find.widgetWithText(OutlinedButton, 'Connect'));
      await t.pumpAndSettle();

      await t.scrollUntilVisible(
        find.text('Connected to your scooter'),
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Connected to your scooter'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('Send Apex to scooter'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Send Apex to scooter'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('Manage'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(find.text('Manage'));
      await t.pumpAndSettle();
      expect(find.text('Your scooter'), findsOneWidget);
    },
  );
}
