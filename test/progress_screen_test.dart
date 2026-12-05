import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/progress_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

class _Fixed extends OperationNotifier {
  _Fixed(this.initial);
  final OperationState initial;
  @override
  OperationState? build() => initial;
}

OpStep _step(StepState s) => OpStep('verify', 'Check the signature')..state = s;

Future<void> _show(WidgetTester t, OperationState op) => t.pumpWidget(ProviderScope(
      overrides: [operationProvider.overrideWith(() => _Fixed(op))],
      child: const MaterialApp(home: ProgressScreen()),
    ));

/// The progress spinner never settles while the operation runs.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

const _manual = (url: 'https://github.com/abhijithvijayan/opendash-companion/releases/latest', hint: 'Get it by hand.', canPickApk: false);

void main() {
  testWidgets('a failed update offers the release page to download it by hand', (t) async {
    await _show(t, OperationState('Updating this app to 0.2.1', [_step(StepState.failed)], running: false, manual: _manual));
    expect(find.text('Download from GitHub'), findsOneWidget);
    expect(find.text('Get it by hand.'), findsOneWidget);
  });

  testWidgets('not while it runs, not once it worked, and not for an operation with no such page', (t) async {
    await _show(t, OperationState('Updating', [_step(StepState.running)], running: true, manual: _manual));
    expect(find.text('Download from GitHub'), findsNothing);
    await _show(t, OperationState('Updating', [_step(StepState.done)], running: false, manual: _manual));
    expect(find.text('Download from GitHub'), findsNothing);
    await _show(t, OperationState('Installing OpenDash', [_step(StepState.failed)], running: false));
    expect(find.text('Download from GitHub'), findsNothing);
  });

  testWidgets('an install that has sent every byte says it is installing on the scooter, not a frozen 100%', (t) async {
    final sending = OpStep('install', 'Install OpenDash')
      ..state = StepState.running
      ..progress = 0.5;
    await _show(t, OperationState('Installing OpenDash', [sending], running: true));
    expect(find.text('50%'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    final installing = OpStep('install', 'Install OpenDash')
      ..state = StepState.running
      ..detail = kInstallingOnScooter;
    await _show(t, OperationState('Installing OpenDash 0.3.9', [installing], running: true));
    expect(find.text('Installing on the scooter…'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('back while an operation runs asks, and stopping cancels it at once', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Prefs(await SharedPreferences.getInstance());
    final tmp = Directory.systemTemp.createTempSync('progress');
    final c = ProviderContainer(overrides: [
      prefsProvider.overrideWithValue(prefs),
      adbProvider.overrideWithValue(FakeAdb()),
      appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/c.log'))),
    ]);
    addTearDown(c.dispose);
    await t.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProgressScreen())),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    final never = Completer<void>();
    unawaited(c.read(operationProvider.notifier).start(
          Operation('Installing OpenDash', [(OpStep('wait', 'Wait'), (s, ch) => never.future)]),
        ));
    await t.tap(find.text('go'));
    await settle(t);

    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('Stop?'), findsOneWidget);
    await t.tap(find.text('Keep going'));
    await settle(t);
    expect(c.read(operationProvider)!.running, isTrue);
    expect(find.byType(ProgressScreen), findsOneWidget);

    await t.binding.handlePopRoute();
    await settle(t);
    await t.tap(find.text('Stop'));
    await settle(t);
    final op = c.read(operationProvider)!;
    expect(op.running, isFalse);
    expect(op.cancelled, isTrue);
    expect(op.steps.single.state, StepState.cancelled);
    expect(find.text('Done'), findsOneWidget);
  });
}
