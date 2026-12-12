import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/releases/release.dart';
import 'package:opendash_companion/ui/progress_screen.dart';
import 'package:opendash_companion/ui/update_alerts.dart';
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
  testWidgets('work on the scooter says so while it runs, with the network hint', (t) async {
    await _show(t, OperationState('Installing OpenDash', [_step(StepState.running)], running: true));
    await settle(t);
    expect(find.text('Working on your scooter'), findsOneWidget);
    expect(find.text('Keep the phone and the scooter on the same network until this finishes.'), findsOneWidget);
  });

  testWidgets("this app's own update names no scooter while it runs", (t) async {
    await _show(t, OperationState('Updating this app to 0.4.4', [_step(StepState.running)], running: true, onScooter: false));
    await settle(t);
    expect(find.text('Getting the update ready'), findsOneWidget);
    expect(find.textContaining('scooter'), findsNothing);
  });

  testWidgets('a send on a lost link offers Reconnect; a stopped send says what happened', (t) async {
    final lost = OpStep('send', 'Send to the scooter')
      ..state = StepState.failed
      ..detail = kLostScooter;
    await _show(t, OperationState('Sending Gta', [lost], running: false));
    expect(find.text(kLostScooter), findsOneWidget);
    expect(find.byKey(const ValueKey('reconnect-after-send')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await _show(t, OperationState('Sending Gta', [_step(StepState.failed)], running: false));
    expect(find.byKey(const ValueKey('reconnect-after-send')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await _show(
      t,
      OperationState(
        'Sending Gta',
        [_step(StepState.cancelled)],
        running: false,
        cancelled: true,
        cancelNote: 'Withdrawn: OpenDash had not taken it yet.',
      ),
    );
    expect(find.text('Withdrawn: OpenDash had not taken it yet.'), findsOneWidget);
  });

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

  group('update alerts after an OpenDash install', () {
    late Prefs prefs;
    late List<String> calls;
    var allowed = false;
    var grant = false;
    var prompted = false;

    Future<void> showAlerts(WidgetTester t, OperationState op) async {
      await t.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          operationProvider.overrideWith(() => _Fixed(op)),
          prefsProvider.overrideWithValue(prefs),
          companionReleaseProvider.overrideWith((ref) async => const ReleaseMissing()),
          alertsPlatformProvider.overrideWithValue((
            allowed: () async => allowed,
            request: () async {
              calls.add('request');
              if (grant) allowed = true;
              return (granted: grant, prompted: grant || prompted);
            },
            openSettings: () async {
              calls.add('settings');
              return true;
            },
            schedule: () async => calls.add('schedule'),
          )),
        ],
        child: const MaterialApp(home: ProgressScreen()),
      ));
      await t.pump();
    }

    OperationState installed({bool failed = false}) => OperationState(
        'Installing OpenDash', [_step(failed ? StepState.failed : StepState.done)],
        running: false, remindsOfUpdates: true);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = Prefs(await SharedPreferences.getInstance());
      calls = [];
      allowed = false;
      grant = false;
      prompted = false;
    });

    testWidgets('notifications off: the card asks, and Android grants', (t) async {
      grant = true;
      await showAlerts(t, installed());
      expect(find.byKey(const ValueKey('update-alerts')), findsOneWidget);
      await t.tap(find.text('Turn on'));
      await t.pump();
      await t.pump();
      expect(calls, ['request', 'schedule']);
      expect(prefs.notifyUpdates, isTrue);
      expect(find.byKey(const ValueKey('update-alerts')), findsNothing);
    });

    testWidgets('a rider who says no to the prompt is not sent to settings', (t) async {
      prompted = true;
      await showAlerts(t, installed());
      await t.tap(find.text('Turn on'));
      await t.pump();
      expect(calls, ['request']);
      expect(find.byKey(const ValueKey('update-alerts')), findsOneWidget, reason: 'asked again after the next install');
    });

    testWidgets('once Android stops prompting, the card opens its settings', (t) async {
      await showAlerts(t, installed());
      await t.tap(find.text('Turn on'));
      await t.pump();
      expect(calls, ['request', 'settings']);
    });

    testWidgets('a rider who turned alerts off in About is still asked after an install', (t) async {
      allowed = true;
      await prefs.setNotifyUpdates(false);
      await showAlerts(t, installed());
      expect(find.byKey(const ValueKey('update-alerts')), findsOneWidget);
    });

    testWidgets('not when alerts are on, nor after a failed install or other work', (t) async {
      allowed = true;
      await showAlerts(t, installed());
      expect(find.byKey(const ValueKey('update-alerts')), findsNothing);
      allowed = false;
      await showAlerts(t, installed(failed: true));
      expect(find.byKey(const ValueKey('update-alerts')), findsNothing);
      await showAlerts(t, OperationState('Removing Brave', [_step(StepState.done)], running: false));
      expect(find.byKey(const ValueKey('update-alerts')), findsNothing);
    });
  });
}
