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

Future<void> revealThemeItem(WidgetTester t, Finder item) async {
  final list = find.byKey(const ValueKey('themes-screen-list'));
  final scroll = find.byType(Scrollable).first;
  var delta = -320.0;
  for (var i = 0; i < 20 && item.evaluate().isEmpty; i++) {
    final before = t.state<ScrollableState>(scroll).position.pixels;
    await t.drag(list, Offset(0, delta));
    await t.pumpAndSettle();
    final position = t.state<ScrollableState>(scroll).position;
    if (position.pixels == before ||
        (delta < 0 && position.pixels >= position.maxScrollExtent)) {
      delta = -delta;
    }
  }
  expect(item, findsOneWidget);
  await t.ensureVisible(item);
  await t.pumpAndSettle();
}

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
    final connect = find.byKey(const ValueKey('themes-connect'));
    await revealThemeItem(t, connect);
    expect(connect, findsOneWidget);

    final makeOwn = find.byKey(const ValueKey('make-own'));
    await revealThemeItem(t, makeOwn);
    expect(find.text('BETA'), findsOneWidget);
    await t.tap(makeOwn);
    await t.pumpAndSettle();
    expect(find.text('Create a wallpaper theme'), findsOneWidget);
    expect(find.text('Photo & layout'), findsOneWidget);
    expect(find.text('Photo First'), findsOneWidget);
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
      await revealThemeItem(t, apex);
      await t.tap(apex);
      await t.pumpAndSettle();

      final connect = find.byKey(const ValueKey('themes-connect'));
      await revealThemeItem(t, connect);
      await t.tap(connect);
      await t.pumpAndSettle();
      expect(find.text('Connect to your scooter'), findsOneWidget);
      await t.enterText(find.byType(TextField), '10.1.1.5');
      await t.tap(find.widgetWithText(OutlinedButton, 'Connect'));
      await t.pumpAndSettle();

      await revealThemeItem(t, find.text('Connected to your scooter'));
      expect(find.text('Connected to your scooter'), findsOneWidget);
      await revealThemeItem(t, find.text('Send Apex to scooter'));
      expect(find.text('Send Apex to scooter'), findsOneWidget);
      await revealThemeItem(t, find.text('Manage'));
      await t.tap(find.text('Manage'));
      await t.pumpAndSettle();
      expect(find.text('Your scooter'), findsOneWidget);
    },
  );
}
