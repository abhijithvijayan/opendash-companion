import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/ui/restart_dialog.dart';

import 'fake_adb.dart';

const _head = 'Broadcasting: Intent { act=in.abhijithvijayan.opendash.RESTART_CHECK flg=0x400000 '
    'cmp=in.abhijithvijayan.opendash/.CompanionQueryReceiver }\n';

String _answered(String json) => '${_head}Broadcast completed: result=1, data="$json"\n';

const _cleared = RestartCheck(answered: true, live: true, ok: true);
const _moving = RestartCheck(answered: true, live: true, ok: false, why: 'Park the scooter to restart');

Future<List<OpStep>> _finish(Operation op) => op.run().last;

void main() {
  group('parseRestartCheck', () {
    test('an OpenDash that answered', () {
      final c = parseRestartCheck(_answered('{"v":1,"live":true,"ok":true}'));
      expect((c.answered, c.cleared, c.blocked), (true, true, false));
    });

    test('a live no carries the reason', () {
      final c = parseRestartCheck(_answered('{"v":1,"live":true,"ok":false,"why":"Unplug the charger to restart"}'));
      expect(c.blocked, isTrue);
      expect(restartRefusal(c), 'Unplug the charger to restart.');
    });

    test('no live data is neither cleared nor blocked', () {
      final c = parseRestartCheck(_answered('{"v":1,"live":false,"ok":false}'));
      expect((c.answered, c.cleared, c.blocked), (true, false, false));
    });

    test('no receiver, a stopped OpenDash, or junk: unknown', () {
      for (final out in ['${_head}Broadcast completed: result=0\n', '', _answered('not json'), _answered('{"live":1}')]) {
        final c = parseRestartCheck(out);
        expect((c.answered, c.cleared, c.blocked), (false, false, false), reason: out);
      }
    });
  });

  test('asks with one broadcast to OpenDash, bounded on the scooter too', () async {
    final adb = FakeAdb(answers: {'timeout 4 am broadcast': _answered('{"v":1,"live":true,"ok":true}')});
    expect((await askRestartCheck(adb)).cleared, isTrue);
    expect(adb.log, [
      'timeout 4 am broadcast -a in.abhijithvijayan.opendash.RESTART_CHECK -n in.abhijithvijayan.opendash/.CompanionQueryReceiver',
    ]);
  });

  test('a lost link or a hung shell is unknown, never a no', () async {
    final lost = FakeAdb(onShell: (_) => throw const AdbFailure('gone'));
    expect((await askRestartCheck(lost)).answered, isFalse);
    final hung = _HungAdb();
    expect((await askRestartCheck(hung, timeout: const Duration(milliseconds: 10))).answered, isFalse);
  });

  group('rebootScooterOps', () {
    test('checked parked: restarts', () async {
      final adb = FakeAdb();
      final steps = await _finish(rebootScooterOps(adb, riderVouched: false, check: () async => _cleared));
      expect(steps.map((s) => s.state), [StepState.done, StepState.done]);
      expect(adb.log, ['reboot']);
    });

    test('moving or charging at the tap: never restarts, even if the rider said parked', () async {
      final adb = FakeAdb();
      final steps = await _finish(rebootScooterOps(adb, riderVouched: true, check: () async => _moving));
      expect(steps.first.state, StepState.failed);
      expect(steps.first.detail, 'Park the scooter to restart.');
      expect(adb.log, isEmpty);
    });

    test('no answer: only with the rider saying parked', () async {
      final adb = FakeAdb();
      final refused = await _finish(rebootScooterOps(adb, riderVouched: false, check: () async => RestartCheck.unknown));
      expect(refused.first.state, StepState.failed);
      expect(adb.log, isEmpty);
      final vouched = await _finish(rebootScooterOps(adb, riderVouched: true, check: () async => RestartCheck.unknown));
      expect(vouched.last.state, StepState.done);
      expect(adb.log, ['reboot']);
    });

    test('a reboot nobody answers (the head unit went off Wi-Fi) is a restart sent, not a stuck step or a warning', () async {
      final adb = FakeAdb()..beforeShell = (cmd) => cmd == 'reboot' ? Completer<void>().future : Future.value();
      final steps = await _finish(rebootScooterOps(adb, riderVouched: false, check: () async => _cleared, answerWithin: const Duration(milliseconds: 20)));
      expect(steps.last.state, StepState.done);
      expect(steps.last.detail, kRestartSent);
      expect(adb.log, ['reboot']);
    });

    test('not connected at all is an error: reboot never went out', () async {
      final adb = FakeAdb(onShell: (cmd) => cmd == 'reboot' ? throw const AdbFailure('Not connected to the scooter.', linkWasUp: false) : null);
      final steps = await _finish(rebootScooterOps(adb, riderVouched: false, check: () async => _cleared));
      expect(steps.last.state, StepState.failed);
    });

    test('the link dropping as it restarts is a restart sent', () async {
      final adb = FakeAdb(onShell: (cmd) => cmd == 'reboot' ? throw const AdbFailure('gone') : null);
      final steps = await _finish(rebootScooterOps(adb, riderVouched: false, check: () async => _cleared));
      expect(steps.last.state, StepState.done);
      expect(steps.last.detail, kRestartSent);
    });
  });

  group('dialog', () {
    Future<Future<bool?>> open(WidgetTester tester, RestartCheck check) async {
      late Future<bool?> result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = showRestartScooterDialog(context, Future.value(check)),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump();
      return result;
    }

    testWidgets('checked parked: restart counts down and confirms without a tick', (tester) async {
      final result = await open(tester, _cleared);
      expect(find.text('Restart (10)'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Restart (7)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('restart-confirm')));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
    });

    testWidgets('closes itself when the time runs out', (tester) async {
      final result = await open(tester, _cleared);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.byType(RestartScooterDialog), findsNothing);
      expect(await result, isNull);
    });

    testWidgets('moving: says why, offers no restart', (tester) async {
      final result = await open(tester, _moving);
      expect(find.text("Can't restart now"), findsOneWidget);
      expect(find.byKey(const ValueKey('restart-confirm')), findsNothing);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(await result, isNull);
    });

    testWidgets('unknown: restart stays off until the rider ticks parked', (tester) async {
      final result = await open(tester, RestartCheck.unknown);
      final button = find.byKey(const ValueKey('restart-confirm'));
      expect(tester.widget<TextButton>(button).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('restart-parked')));
      await tester.pump();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(await result, isTrue);
    });
  });
}

class _HungAdb extends FakeAdb {
  @override
  Future<ShellReply> shell(String cmd) => Completer<ShellReply>().future;
}
