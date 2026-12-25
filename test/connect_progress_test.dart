import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/connect_progress.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

void main() {
  Future<ProviderContainer> show(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({});
    final p = Prefs(await SharedPreferences.getInstance());
    final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(p), adbProvider.overrideWithValue(FakeAdb())]);
    addTearDown(c.dispose);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const MaterialApp(home: Scaffold(body: ConnectSteps()))));
    return c;
  }

  testWidgets('names each step, the access step only when it happens, and counts the apps', (t) async {
    final c = await show(t);
    final n = c.read(connectProgressProvider.notifier)..begin();
    await t.pump();
    expect(find.text('Finding the scooter'), findsOneWidget);
    expect(find.text('Setting up access'), findsNothing);
    n.to(ConnectStep.access);
    await t.pump();
    expect(find.text('Setting up access'), findsOneWidget);
    n.to(ConnectStep.apps, done: 4, total: 11);
    await t.pump();
    expect(find.text('Reading the apps, 4 of 11'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(4));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('after 8 s on one step it says so and offers Cancel; a step that moves starts over', (t) async {
    final c = await show(t);
    final n = c.read(connectProgressProvider.notifier)..begin();
    await t.pump(const Duration(seconds: 7));
    n.to(ConnectStep.signingIn);
    await t.pump();
    await t.pump(const Duration(seconds: 7));
    expect(find.byKey(const ValueKey('connect-cancel')), findsNothing);
    await t.pump(const Duration(seconds: 2));
    expect(find.byKey(const ValueKey('connect-slow')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('connect-cancel')));
    await t.pump();
    expect(c.read(connectProgressProvider), isNull);
    expect(c.read(connectionProvider).busy, isFalse);
    await t.pumpWidget(const SizedBox());
  });
}
