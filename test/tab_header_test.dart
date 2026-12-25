import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/ui/apps_actions.dart' show appsConnectProvider;

import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

const _stock = {'pm path com.olaelectric.hmiclient': 'package:/stock.apk'};

Finder _chip(String label) => find.descendant(of: find.byKey(const ValueKey('connection-chip')), matching: find.text(label));

Future<void> _tab(WidgetTester t, String key) async {
  await t.tap(find.byKey(ValueKey(key)));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('every tab says the connection in its title bar, and Not connected connects from Themes', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: FakeAdb(answers: _stock));
    expect(find.widgetWithText(AppBar, 'Scooter'), findsOneWidget);
    expect(_chip('Not connected'), findsOneWidget);

    await _tab(t, 'tab-apps');
    expect(find.widgetWithText(AppBar, 'Apps'), findsOneWidget);
    expect(_chip('Not connected'), findsOneWidget);

    await _tab(t, 'tab-themes');
    expect(find.widgetWithText(AppBar, 'Themes'), findsOneWidget);
    expect(_chip('Not connected'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('connection-chip')));
    await t.pumpAndSettle();
    expect(find.text('Connect to your scooter'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.widgetWithText(OutlinedButton, 'Connect'));
    await t.pumpAndSettle();

    // Back on Themes, connected; the chip now leads to the Scooter tab.
    expect(find.widgetWithText(AppBar, 'Themes'), findsOneWidget);
    expect(_chip('Connected'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('connection-chip')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scooter-header')), findsOneWidget);
    expect(_chip('Connected'), findsOneWidget);
    expect(find.text('10.1.1.5'), findsOneWidget);
  });

  testWidgets('the Apps chip connects with the Apps flow, then opens the Scooter tab once connected', (t) async {
    var asked = 0;
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: FakeAdb(answers: _stock), extra: [
      appsConnectProvider.overrideWithValue((context) async => asked++),
    ]);
    await _tab(t, 'tab-apps');
    await t.tap(find.byKey(const ValueKey('connection-chip')));
    await t.pumpAndSettle();
    expect(asked, 1);
    expect(find.widgetWithText(AppBar, 'Apps'), findsOneWidget);

    await _tab(t, 'tab-themes');
    await t.tap(find.byKey(const ValueKey('connection-chip')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '10.1.1.5');
    await t.tap(find.widgetWithText(OutlinedButton, 'Connect'));
    await t.pumpAndSettle();

    await _tab(t, 'tab-apps');
    expect(_chip('Connected'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('connection-chip')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scooter-header')), findsOneWidget);
    expect(asked, 1);
  });
}
