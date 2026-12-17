import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/pm_errors.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';
import 'fake_diagnostics.dart';

Future<List<OpStep>> finish(Operation op) => op.run().last;

void main() {
  test('an install from a file cleans up after itself, also when the install fails', () async {
    var cleaned = 0;
    await finish(installOps(FakeAdb(), '/c/o.apk', makeHome: false, cleanup: () async => cleaned++));
    final failed = installOps(FakeAdb(installError: const InstallFailure('Failure [INSTALL_FAILED_INVALID_APK]')), '/c/o.apk',
        makeHome: false, cleanup: () async => cleaned++);
    await finish(failed);
    expect(failed.failed, isTrue);
    expect(cleaned, 2);
  });

  test('install runs the steps in order', () async {
    final adb = FakeAdb(answers: {'cmd package set-home-activity': 'Success', 'am start': 'Status: ok'});
    final steps = await finish(installOps(adb, '/c/o.apk', makeHome: true));
    expect(adb.log, [
      'settings get secure screensaver_enabled',
      'settings put secure screensaver_enabled 0',
      'timeout 4 am broadcast -a in.abhijithvijayan.opendash.UPDATING -n in.abhijithvijayan.opendash/.CompanionQueryReceiver',
      'am broadcast -a in.abhijithvijayan.opendash.helper.UPDATING -n in.abhijithvijayan.opendash.helper/.UpdateReceiver --es phase start --el expect_ms 180000',
      'am force-stop in.abhijithvijayan.opendash',
      'install /c/o.apk -r -g',
      'am broadcast -a in.abhijithvijayan.opendash.helper.UPDATING -n in.abhijithvijayan.opendash.helper/.UpdateReceiver --es phase done',
      'cmd package set-home-activity in.abhijithvijayan.opendash/.MainActivity',
      'dumpsys power | grep mWakefulness=',
      'input keyevent KEYCODE_WAKEUP',
      'am force-stop in.abhijithvijayan.opendash',
      'am start -a android.intent.action.MAIN -c android.intent.category.HOME',
    ]);
    expect(steps.every((s) => s.state == StepState.done), isTrue);
  });

  group('OpenDash told it is being updated', () {
    const updating = 'timeout 4 am broadcast -a in.abhijithvijayan.opendash.UPDATING -n in.abhijithvijayan.opendash/.CompanionQueryReceiver';

    test('one that says it showed it is given a moment on screen before the stop', () async {
      final adb = FakeAdb(answers: {updating: 'Broadcasting: Intent { }\nBroadcast completed: result=1, data="{"v":1,"shown":true}"'});
      final watch = Stopwatch()..start();
      await finish(installOps(adb, '/c/o.apk', makeHome: false));
      expect(watch.elapsed, greaterThanOrEqualTo(const Duration(seconds: 2)));
      expect(adb.log, containsAllInOrder([updating, contains('helper.UPDATING'), 'am force-stop in.abhijithvijayan.opendash', 'install /c/o.apk -r -g']));
    });

    test('one that did not show it, too old to know or not answering, costs no wait', () async {
      for (final answer in ['Broadcast completed: result=1, data="{"v":1,"shown":false}"', 'Broadcast completed: result=0', '']) {
        final adb = FakeAdb(answers: {updating: answer});
        final watch = Stopwatch()..start();
        await finish(installOps(adb, '/c/o.apk', makeHome: false));
        expect(watch.elapsed, lessThan(const Duration(seconds: 1)), reason: answer);
      }
      expect(await tellOpenDashUpdating(FakeAdb(onShell: (_) => throw const AdbFailure('gone'))), isFalse);
    });
  });

  test('install without home skips set-home-activity', () async {
    final adb = FakeAdb();
    await finish(installOps(adb, '/c/o.apk', makeHome: false));
    expect(adb.log.any((c) => c.contains('set-home-activity')), isFalse);
  });

  test('install stops at a failing step', () async {
    final adb = FakeAdb(installError: const InstallFailure('Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]'));
    final steps = await finish(installOps(adb, '/c/o.apk', makeHome: true));
    final install = steps.firstWhere((s) => s.id == 'install');
    expect(install.state, StepState.failed);
    expect(install.detail, kInstallKeyDiffers);
    expect(steps.firstWhere((s) => s.id == 'launch').state, StepState.waiting);
    expect(adb.log.any((c) => c.startsWith('am start')), isFalse);
  });

  test('a lost connection fails the running step with a plain message', () async {
    final adb = FakeAdb(installError: const AdbFailure('Lost the connection to the scooter.'));
    final steps = await finish(installOps(adb, '/c/o.apk', makeHome: true));
    expect(steps.firstWhere((s) => s.id == 'install').detail, 'Lost the connection to the scooter.');
  });

  test('a start told OpenDash is stopped already does not stop it again', () async {
    final adb = FakeAdb(answers: {'am start': 'Status: ok'});
    await finish(Operation('t', [launchStep(adb, viaHome: false, stop: false)]));
    expect(adb.log, [
      'dumpsys power | grep mWakefulness=',
      'input keyevent KEYCODE_WAKEUP',
      'am start -W -n in.abhijithvijayan.opendash/.MainActivity',
    ]);
  });

  for (final state in ['Asleep', 'Dozing']) {
    test('a screen that is $state is not woken: OpenDash starts without lighting it', () async {
      final adb = FakeAdb(answers: {'dumpsys power': '  mWakefulness=$state\n', 'am start': 'Status: ok'});
      final steps = await finish(launchOps(adb, viaHome: true));
      expect(adb.log, [
        'dumpsys power | grep mWakefulness=',
        'am force-stop in.abhijithvijayan.opendash',
        'am start -a android.intent.action.MAIN -c android.intent.category.HOME',
      ]);
      expect(steps.single.state, StepState.done);
    });
  }

  test('an awake screen is woken, to clear the screensaver or a halted dashboard', () async {
    final adb = FakeAdb(answers: {'dumpsys power': '  mWakefulness=Awake\n', 'am start': 'Status: ok'});
    await finish(launchOps(adb, viaHome: true));
    expect(adb.log, contains('input keyevent KEYCODE_WAKEUP'));
  });

  test('a screen state that cannot be read is woken, as before', () async {
    final adb = FakeAdb(
      answers: {'dumpsys power': '  mWakefulness=Asleep\n', 'am start': 'Status: ok'},
      onShell: (c) => c.startsWith('dumpsys power') ? ShellReply(output: 'grep: not found', exitCode: 1) : null,
    );
    await finish(launchOps(adb, viaHome: true));
    expect(adb.log, contains('input keyevent KEYCODE_WAKEUP'));
  });

  test('parseWakefulness reads the state, and nothing from mWakefulnessChanging', () {
    expect(parseWakefulness('  mWakefulness=Dozing\n  mWakefulnessChanging=false'), 'Dozing');
    expect(parseWakefulness('mWakefulnessChanging=false'), isNull);
    expect(parseWakefulness(''), isNull);
  });

  test('a screensaver already off is not written, and the step says so', () async {
    final adb = FakeAdb(answers: {'settings get secure screensaver_enabled': '0\n', 'am start': 'Status: ok'});
    final steps = await finish(installOps(adb, '/c/o.apk', makeHome: false));
    expect(adb.log, isNot(contains('settings put secure screensaver_enabled 0')));
    final step = steps.firstWhere((s) => s.id == 'screensaver');
    expect(step.state, StepState.done);
    expect(step.detail, kScreensaverAlreadyOff);
  });

  for (final value in ['1', 'null']) {
    test('a screensaver setting of $value is turned off', () async {
      final adb = FakeAdb(answers: {'settings get secure screensaver_enabled': '$value\n', 'am start': 'Status: ok'});
      final steps = await finish(installOps(adb, '/c/o.apk', makeHome: false));
      expect(adb.log, containsAllInOrder(['settings get secure screensaver_enabled', 'settings put secure screensaver_enabled 0']));
      expect(steps.firstWhere((s) => s.id == 'screensaver').detail, isNull);
    });
  }

  test('launch error output fails the step', () async {
    final adb = FakeAdb(answers: {'am start': 'Error: Activity class does not exist.'});
    final steps = await finish(launchOps(adb, viaHome: false));
    expect(adb.log, [
      'dumpsys power | grep mWakefulness=',
      'input keyevent KEYCODE_WAKEUP',
      'am force-stop in.abhijithvijayan.opendash',
      'am start -S -W -n in.abhijithvijayan.opendash/.MainActivity',
    ]);
    expect(steps.single.state, StepState.failed);
  });

  test('a step can see that its operation was cancelled (so long work can bail)', () {
    final op = Operation('t', [(OpStep('a', 'A'), (s, ch) async {})]);
    expect(op.steps.single.cancelled, isFalse);
    op.cancel();
    expect(op.steps.single.cancelled, isTrue);
  });

  test('cancelling an operation stops it and leaves the remaining steps unrun', () async {
    late Operation op;
    op = Operation('t', [
      (OpStep('a', 'A'), (step, changed) async => op.cancel()),
      (OpStep('b', 'B'), (step, changed) async => fail('must not run after cancel')),
    ]);
    final steps = await op.run().last;
    expect(op.cancelled, isTrue);
    expect(steps.firstWhere((s) => s.id == 'b').state, StepState.waiting);
  });

  test('a cancel ends a step that is waiting on something at once, and it reads as cancelled', () async {
    final never = Completer<void>();
    final op = Operation('t', [
      (OpStep('a', 'A'), (step, changed) => never.future),
      (OpStep('b', 'B'), (step, changed) async => fail('must not run after cancel')),
    ]);
    final done = op.run().last;
    await pumpEventQueue();
    final clock = Stopwatch()..start();
    op.cancel();
    final steps = await done;
    expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
    expect(steps.first.state, StepState.cancelled);
    expect(steps.last.state, StepState.waiting);
  });

  test('a step whose work ends after the cancel is not recorded as done, and its late changes go nowhere', () async {
    final finish = Completer<void>();
    late Operation op;
    op = Operation('t', [
      (OpStep('a', 'A'), (step, changed) async {
        await finish.future;
        changed();
        throw const StepWarning('late');
      }),
    ]);
    final done = op.run().toList();
    await pumpEventQueue();
    op.cancel();
    final snapshots = await done;
    finish.complete();
    await pumpEventQueue();
    expect(snapshots.last.single.state, StepState.cancelled);
    expect(snapshots.last.single.detail, isNull);
  });

  test('work after the steps starts only when they all went through, before the cleanup', () async {
    final order = <String>[];
    final ok = Operation('t', [(OpStep('a', 'A'), (s, c) async {})],
        afterwards: () async {
          order.add('afterwards');
          return 'line';
        },
        cleanup: () async => order.add('cleanup'));
    await ok.run().last;
    expect(order, ['afterwards', 'cleanup']);
    expect(await ok.background, 'line');
    final failed = Operation('t', [(OpStep('a', 'A'), (s, c) async => throw const StepError('no'))],
        afterwards: () async => fail('must not start'));
    await failed.run().last;
    expect(failed.background, isNull);
    late Operation cancelled;
    cancelled = Operation('t', [(OpStep('a', 'A'), (s, c) async => cancelled.cancel())],
        afterwards: () async => fail('must not start'));
    await cancelled.run().last;
    expect(cancelled.background, isNull);
  });

  test('a step that fails because of a cancel is marked cancelled, not failed', () async {
    late Operation op;
    op = Operation('t', [
      (OpStep('a', 'A'), (step, changed) async {
        op.cancel();
        throw const AdbFailure('Lost the connection to the scooter.');
      }),
    ]);
    final steps = await op.run().last;
    expect(steps.single.state, StepState.cancelled);
    expect(steps.single.detail, isNull);
  });

  test('launch stock dash via home wakes, force-stops stock, then fires the HOME intent', () async {
    final adb = FakeAdb(answers: {'am start': 'Starting: Intent { act=android.intent.action.MAIN }'});
    final steps = await finish(launchStockOps(adb, viaHome: true));
    expect(adb.log, [
      'dumpsys power | grep mWakefulness=',
      'input keyevent KEYCODE_WAKEUP',
      'am force-stop com.olaelectric.hmiclient',
      'am start -a android.intent.action.MAIN -c android.intent.category.HOME',
    ]);
    expect(steps.single.state, StepState.done);
  });

  test('launch stock dash directly when the stock dash is not the home app', () async {
    final adb = FakeAdb(answers: {'am start': 'Status: ok'});
    final steps = await finish(launchStockOps(adb, viaHome: false));
    expect(adb.log, [
      'dumpsys power | grep mWakefulness=',
      'input keyevent KEYCODE_WAKEUP',
      'am force-stop com.olaelectric.hmiclient',
      'am start -S -W -n com.olaelectric.hmiclient/.MainActivity',
    ]);
    expect(steps.single.state, StepState.done);
  });

  test('launch via home wakes, force-stops, then fires the HOME intent', () async {
    final adb = FakeAdb(answers: {'am start': 'Starting: Intent { act=android.intent.action.MAIN }'});
    final steps = await finish(launchOps(adb, viaHome: true));
    expect(adb.log, [
      'dumpsys power | grep mWakefulness=',
      'input keyevent KEYCODE_WAKEUP',
      'am force-stop in.abhijithvijayan.opendash',
      'am start -a android.intent.action.MAIN -c android.intent.category.HOME',
    ]);
    expect(steps.single.state, StepState.done);
  });

  test('home launch error output fails the step too', () async {
    final adb = FakeAdb(answers: {'am start': 'Error: no home'});
    final steps = await finish(launchOps(adb, viaHome: true));
    expect(steps.single.state, StepState.failed);
  });

  test('home screen refusal is a warning, the launch still runs', () async {
    final adb = FakeAdb(answers: {'cmd package set-home-activity': 'Error: unknown command', 'am start': 'Status: ok'});
    final steps = await finish(installOps(adb, '/c/o.apk', makeHome: true));
    expect(steps.firstWhere((s) => s.id == 'home').state, StepState.warning);
    expect(steps.firstWhere((s) => s.id == 'launch').state, StepState.done);
  });

  test('uninstall gives home back, starts stock, uninstalls — and leaves density alone', () async {
    final adb = FakeAdb(answers: {'pm uninstall': 'Success', 'cmd package set-home-activity': 'Success'});
    final steps = await finish(uninstallOps(adb));
    expect(adb.log, [
      'cmd package set-home-activity com.olaelectric.hmiclient/.MainActivity',
      'am start -n com.olaelectric.hmiclient/.MainActivity',
      'settings get secure enabled_accessibility_services',
      'pm path in.abhijithvijayan.opendash.helper',
      'pm path in.abhijithvijayan.opendash.link',
      'pm uninstall in.abhijithvijayan.opendash',
    ]);
    expect(adb.log.any((l) => l.contains('density')), isFalse);
    expect(steps.every((s) => s.state == StepState.done), isTrue);
  });

  test('a stock dashboard slow to start never holds the uninstall', () async {
    final adb = FakeAdb(answers: {'pm uninstall': 'Success', 'cmd package set-home-activity': 'Success'});
    adb.beforeShell = (cmd) => cmd.startsWith('am start') ? Completer<void>().future : Future<void>.value();
    final steps = await finish(uninstallOps(adb, stockStartWithin: const Duration(milliseconds: 50)));
    expect(steps.firstWhere((s) => s.id == 'stock').state, StepState.warning);
    expect(steps.firstWhere((s) => s.id == 'uninstall').state, StepState.done);
  });

  test('a stopped uninstall says what it did and did not do', () {
    final steps = [
      OpStep('home', 'Give the home screen back')..state = StepState.done,
      OpStep('stock', 'Start the stock dashboard')..state = StepState.cancelled,
      OpStep('uninstall', 'Uninstall OpenDash'),
    ];
    expect(stoppedPartWay(steps),
        'Done before the stop: Give the home screen back. Not done: Start the stock dashboard; Uninstall OpenDash.');
  });

  test('uninstall restores the prior mode as the last step', () async {
    final adb = FakeAdb(answers: {'pm uninstall': 'Success', 'cmd package set-home-activity': 'Success'});
    final steps = await finish(uninstallOps(adb, host: 'h', priorMode: 'cust', diagnostics: (_) => FakeDiagnostics()));
    expect(adb.log.last, 'setScooterMode h cust');
    expect(steps.last.id, 'mode');
    expect(steps.every((s) => s.state == StepState.done), isTrue);
  });

  test('uninstall skips the mode restore when there is no prior or it is mfg', () async {
    for (final mode in [null, 'mfg']) {
      final adb = FakeAdb(answers: {'pm uninstall': 'Success', 'cmd package set-home-activity': 'Success'});
      await finish(uninstallOps(adb, host: 'h', priorMode: mode, diagnostics: (_) => FakeDiagnostics()));
      expect(adb.log.any((l) => l.startsWith('setScooterMode')), isFalse);
    }
  });

  test('a dropped link while restoring the mode does not fail the uninstall', () async {
    final adb = FakeAdb(answers: {'pm uninstall': 'Success', 'cmd package set-home-activity': 'Success'})..setModeError = const AdbFailure('lost');
    final steps = await finish(uninstallOps(adb, host: 'h', priorMode: 'cust', diagnostics: (_) => FakeDiagnostics()));
    expect(steps.every((s) => s.state == StepState.done), isTrue);
  });

  test('pm uninstall without Success fails', () async {
    final adb = FakeAdb(answers: {'pm uninstall': 'Failure [DELETE_FAILED_INTERNAL_ERROR]', 'cmd package set-home-activity': 'Success', 'pm path': 'package:/data/app/o/base.apk'});
    final steps = await finish(uninstallOps(adb));
    expect(steps.firstWhere((s) => s.id == 'uninstall').state, StepState.failed);
    expect(adb.log.contains('wm density reset'), isFalse);
  });

  test('uninstalling another app', () async {
    final adb = FakeAdb(answers: {'pm uninstall': 'Success'});
    final op = uninstallOtherOps(adb, 'com.example.mod');
    expect(op.title, 'Removing com.example.mod');
    await finish(op);
    expect(adb.log, ['pm uninstall com.example.mod']);
  });

  test('an app from OpenDash\'s catalogue is removed by its name', () async {
    final adb = FakeAdb(answers: {'pm uninstall': 'Success'});
    final op = uninstallOtherOps(adb, 'com.brave.browser');
    expect(op.title, 'Removing Brave');
    await finish(op);
    expect(adb.log, ['pm uninstall com.brave.browser']);
  });

  test('removing an app that is already gone is done, with a note', () async {
    final adb = FakeAdb(answers: {'pm uninstall': 'Failure [DELETE_FAILED_INTERNAL_ERROR]', 'pm path': ''});
    final op = uninstallOtherOps(adb, 'com.brave.browser');
    final steps = await finish(op);
    expect(op.failed, isFalse);
    expect(steps.single.state, StepState.done);
    expect(steps.single.detail, kAlreadyRemoved);
  });

  test('a removal that fails while the app is still there stays failed', () async {
    final adb = FakeAdb(answers: {'pm uninstall': 'Failure [DELETE_FAILED_USER_RESTRICTED]', 'pm path': 'package:/data/app/b/base.apk'});
    final op = uninstallOtherOps(adb, 'com.brave.browser');
    await finish(op);
    expect(op.failed, isTrue);
  });

  test('OpenDash installs ask for update alerts afterwards; other work does not', () {
    expect(installOps(FakeAdb(), '/c/o.apk', makeHome: false).remindsOfUpdates, isTrue);
    expect(uninstallOtherOps(FakeAdb(), 'com.brave.browser').remindsOfUpdates, isFalse);
  });

  test('uninstalling the stock dashboard or Ola packages is refused', () {
    final adb = FakeAdb();
    expect(() => uninstallOtherOps(adb, 'com.olaelectric.hmiclient'), throwsArgumentError);
    expect(() => uninstallOtherOps(adb, 'com.olaelectric.ota'), throwsArgumentError);
  });

  test('OpenDash Helper is never offered for removal on its own: it goes with OpenDash', () {
    expect(() => uninstallOtherOps(FakeAdb(), 'in.abhijithvijayan.opendash.helper'), throwsArgumentError);
  });

  test('readStatus', () async {
    final adb = FakeAdb(answers: {
      'pm path com.olaelectric.hmiclient': 'package:/system/priv-app/HMIClient/HMIClient.apk',
      'dumpsys package in.abhijithvijayan.opendash': '    versionCode=2041 minSdk=24\n    versionName=0.2.1\n',
      'cmd package resolve-activity': 'priority=0\nin.abhijithvijayan.opendash/.MainActivity\n',
      'wm density': 'Physical density: 240\nOverride density: 160\n',
      'pm list packages -3': 'package:in.abhijithvijayan.opendash\npackage:com.example.mod\npackage:com.olaelectric.ota\n',
      'dumpsys package com.example.mod': '    versionCode=3\n    versionName=1.2\n',
      'cat /sdcard/Android/data/in.abhijithvijayan.opendash/files/companion/accepts.json': '{"v":1,"auto":false,"installed":2041,"skipped":0}',
      'cat /sdcard/Android/data/in.abhijithvijayan.opendash/files/companion/incoming/opendash-release.json': '{"build":2050,"apk":"o.apk","sha256":"ab"}',
    });
    final s = await readStatus(adb);
    expect(s.isOlaHeadUnit, isTrue);
    expect(s.openDashVersion, '0.2.1');
    expect(s.openDashBuild, 2041);
    expect(s.openDashIsHome, isTrue);
    expect(s.density, 160);
    expect(s.accepts!.auto, isFalse);
    expect(s.stagedBuild, 2050);
    expect(s.otherApps.map((a) => (a.package, a.versionName, a.isOpenDash)), [
      ('in.abhijithvijayan.opendash', '0.2.1', true),
      ('com.example.mod', '1.2', false),
    ]);
  });

  test('readStatus remembers the entries of the apps OpenDash offers that it finds', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Prefs(await SharedPreferences.getInstance());
    await readStatus(
      FakeAdb(answers: {
        'pm path com.olaelectric.hmiclient': 'package:/system/priv-app/HMIClient/HMIClient.apk',
        'pm list packages -3': 'package:org.breezyweather\npackage:com.example.mod\n',
      }),
      prefs: prefs,
    );
    expect(prefs.rememberedApps.keys, ['org.breezyweather']);
    expect(prefs.rememberedApps['org.breezyweather']!['appName'], 'Breezy Weather');
  });

  test("readStatus keeps the scooter's channel when OpenDash says it, for the background check", () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Prefs(await SharedPreferences.getInstance());
    Future<void> read(String? beta) => readStatus(
          FakeAdb(answers: {
            'pm path com.olaelectric.hmiclient': 'package:/x.apk',
            'dumpsys package in.abhijithvijayan.opendash': '    versionCode=40001\n    versionName=0.5.0\n',
            'cat /sdcard/Android/data/in.abhijithvijayan.opendash/files/companion/accepts.json':
                '{"v":1,"auto":true,"installed":40001,"skipped":0${beta == null ? '' : ',"beta":$beta'}}',
          }),
          prefs: prefs,
        );
    expect(prefs.lastScooterBeta, isNull);
    await read('true');
    expect(prefs.lastScooterBeta, isTrue);
    await read(null);
    expect(prefs.lastScooterBeta, isTrue, reason: 'an OpenDash that does not say keeps what was seen');
    await read('false');
    expect(prefs.lastScooterBeta, isFalse);
  });

  test('readStatus on a device without the stock dashboard, whose package manager answers', () async {
    final s = await readStatus(FakeAdb(answers: {'pm path android': 'package:/system/framework/framework-res.apk'}));
    expect(s.isOlaHeadUnit, isFalse);
    expect(s.openDashBuild, isNull);
  });

  test('a scooter whose package manager is not up yet is not called "not an Ola head unit"', () async {
    // What a head unit says right after its system process restarted.
    final adb = FakeAdb(onShell: (cmd) => cmd.startsWith('pm path') ? ShellReply(output: "cmd: Can't find service: package", exitCode: 20) : null);
    await expectLater(readStatus(adb), throwsA(isA<ScooterNotReady>()));
  });

  test('a status line that gets no answer drops the link at once instead of waiting on it', () async {
    final adb = _Silent();
    await expectLater(
      readStatus(adb, timeout: const Duration(milliseconds: 20)),
      throwsA(isA<AdbFailure>().having((e) => e.message, 'message', 'Lost the connection to the scooter.')),
    );
    expect(adb.disconnects, 1);
  });

  group('an install whose answer was lost', () {
    const dumpsys = 'dumpsys package in.abhijithvijayan.opendash';
    const old = '    versionCode=30800 minSdk=24\n    versionName=0.3.8\n    lastUpdateTime=2026-11-20 10:00:00\n';
    const fresh = '    versionCode=30900 minSdk=24\n    versionName=0.3.9\n    lastUpdateTime=2026-11-28 13:45:30\n';
    const brokenPipe = InstallFailure('Install failed: cmd: Failure calling service package: Broken pipe (32)');
    const stalled = AdbFailure('Lost the connection to the scooter.', cause: 'stalled: no data moved for 30 s');
    const uptime = 'cat /proc/uptime';
    const restart = ['5000.12 9000.00', '41.50 70.00'];
    const noRestart = ['5000.12 9000.00', '5160.40 9300.00'];
    int installs(FakeAdb adb) => adb.log.where((c) => c.startsWith('install ')).length;

    /// Answers [before] until the install has been tried, then each of [after] in turn (the last one for good).
    /// [uptimes]: what `/proc/uptime` says, in turn (the last one for good); none: it can't be read.
    FakeAdb scooter(Object error, String before, List<Object> after, {List<String> uptimes = const [], int? installFailures}) {
      late FakeAdb adb;
      var reads = 0;
      var ups = 0;
      adb = FakeAdb(
        answers: {'cmd package set-home-activity': 'Success', 'am start': 'Status: ok'},
        installError: error,
        installFailures: installFailures,
        onShell: (cmd) {
          if (cmd == uptime) {
            if (uptimes.isEmpty) return ShellReply(output: 'cat: /proc/uptime: Permission denied', exitCode: 1);
            return ShellReply(output: uptimes[ups < uptimes.length ? ups++ : uptimes.length - 1], exitCode: 0);
          }
          if (cmd != dumpsys) return null;
          if (!adb.log.any((c) => c.startsWith('install '))) return ShellReply(output: before, exitCode: 0);
          final a = after[reads < after.length ? reads++ : after.length - 1];
          if (a is String) return ShellReply(output: a, exitCode: 0);
          throw a;
        },
      );
      return adb;
    }

    Operation install(FakeAdb adb, ComeBack comeBack, {int? build = 30900}) =>
        installOps(adb, '/c/o.apk', makeHome: true, comeBack: comeBack, build: build, settle: Duration.zero);

    test('goes on to the home screen and the start when the scooter comes back with this build', () async {
      for (final error in [brokenPipe, const AdbFailure('Lost the connection to the scooter.'), TimeoutException('install')]) {
        final adb = scooter(error, old, ["cmd: Can't find service: package", fresh], uptimes: restart);
        var waits = 0;
        final steps = await finish(install(adb, (stop) async => ++waits > 0));
        expect(waits, 1);
        final step = steps.firstWhere((s) => s.id == 'install');
        expect(step.state, StepState.done, reason: '$error');
        expect(step.detail, 'Installed (the scooter restarted during the install)');
        expect(steps.map((s) => s.state), everyElement(StepState.done));
        expect(adb.log, containsAllInOrder([
          'cmd package set-home-activity in.abhijithvijayan.opendash/.MainActivity',
          'am start -a android.intent.action.MAIN -c android.intent.category.HOME',
        ]));
      }
    });

    test('a first install that went through is told from none by the package being there', () async {
      final adb = scooter(brokenPipe, 'Unable to find package: in.abhijithvijayan.opendash', [fresh]);
      final steps = await finish(install(adb, (stop) async => true));
      expect(steps.firstWhere((s) => s.id == 'install').state, StepState.done);
    });

    test('an install that went through while the scooter did not restart is not said to have restarted', () async {
      final adb = scooter(stalled, old, [fresh], uptimes: noRestart);
      final steps = await finish(install(adb, (stop) async => true));
      final step = steps.firstWhere((s) => s.id == 'install');
      expect(step.state, StepState.done);
      expect(step.detail, kInstalledAfterDrop);
      expect(installs(adb), 1);
    });

    test('fails, saying the scooter restarted, when the old build is still there, and is not tried again', () async {
      final adb = scooter(brokenPipe, old, [old], uptimes: restart);
      final steps = await finish(install(adb, (stop) async => true));
      final step = steps.firstWhere((s) => s.id == 'install');
      expect(step.state, StepState.failed);
      expect(step.detail, 'The scooter restarted during the install, and OpenDash was not installed. Try again.');
      expect(step.cause, contains('scooter restarted: yes'));
      expect(installs(adb), 1, reason: 'an install that a restart cut short may cut the next one short too');
      expect(steps.firstWhere((s) => s.id == 'home').state, StepState.waiting);
      expect(adb.log.any((c) => c.startsWith('am start')), isFalse);
    });

    test('a transfer that stalled while the scooter stayed up is tried once more, and goes on when that one lands', () async {
      final adb = scooter(stalled, 'Unable to find package: in.abhijithvijayan.opendash',
          ['Unable to find package: in.abhijithvijayan.opendash'], uptimes: noRestart, installFailures: 1);
      final steps = await finish(install(adb, (stop) async => true));
      final step = steps.firstWhere((s) => s.id == 'install');
      expect(step.state, StepState.done);
      expect(step.detail, isNull);
      expect(step.cause, allOf(contains('stalled'), contains('scooter restarted: no'), contains('tried again')));
      expect(installs(adb), 2);
      expect(steps.map((s) => s.state), everyElement(StepState.done));
    });

    test('a second try that is cut short the same way fails without a third, and says no restart happened', () async {
      final adb = scooter(stalled, old, [old], uptimes: noRestart);
      final steps = await finish(install(adb, (stop) async => true));
      final step = steps.firstWhere((s) => s.id == 'install');
      expect(step.state, StepState.failed);
      expect(step.detail, kInstallCutShort);
      expect(installs(adb), 2);
    });

    test('with no reading of how long the scooter has been up, it is neither retried nor called a restart', () async {
      final adb = scooter(stalled, old, [old]);
      final steps = await finish(install(adb, (stop) async => true));
      final step = steps.firstWhere((s) => s.id == 'install');
      expect(step.state, StepState.failed);
      expect(step.detail, kInstallCutShort);
      expect(step.cause, contains('scooter restarted: unknown'));
      expect(installs(adb), 1);
    });

    test('the rider can cancel the second try', () async {
      final adb = scooter(stalled, old, [old], uptimes: noRestart);
      late Operation op;
      var waits = 0;
      op = install(adb, (stop) async {
        if (++waits == 2) op.cancel();
        return !stop();
      });
      final steps = await finish(op);
      expect(steps.firstWhere((s) => s.id == 'install').state, StepState.cancelled);
      expect(installs(adb), 2);
    });

    test('a reinstall of the build already there counts only when it was installed again', () async {
      const same = '    versionCode=30900 minSdk=24\n    versionName=0.3.9\n    lastUpdateTime=2026-11-20 10:00:00\n';
      final untouched = await finish(install(scooter(brokenPipe, same, [same]), (stop) async => true));
      expect(untouched.firstWhere((s) => s.id == 'install').state, StepState.failed);
      final again = await finish(install(scooter(brokenPipe, same, [fresh]), (stop) async => true));
      expect(again.firstWhere((s) => s.id == 'install').state, StepState.done);
    });

    test('fails when the scooter is gone for good, without running the later steps', () async {
      final adb = scooter(brokenPipe, old, [fresh]);
      final steps = await finish(install(adb, (stop) async => false));
      final step = steps.firstWhere((s) => s.id == 'install');
      expect(step.state, StepState.failed);
      expect(step.detail, startsWith("The scooter stopped answering during the install and hasn't come back yet."));
      expect(adb.log.where((c) => c == dumpsys), hasLength(1), reason: 'nothing is read over a link that is not there');
    });

    test('a scooter that never says what is installed ends the wait: it is bounded', () async {
      final adb = scooter(brokenPipe, old, ["cmd: Can't find service: package"]);
      final steps = await finish(install(adb, (stop) async => true));
      expect(steps.firstWhere((s) => s.id == 'install').state, StepState.failed);
      expect(adb.log.where((c) => c == dumpsys).length, 41);
    });

    test('a link that drops again while checking is waited for again', () async {
      final adb = scooter(brokenPipe, old, [const AdbFailure('Lost the connection to the scooter.'), fresh]);
      var waits = 0;
      final steps = await finish(install(adb, (stop) async => ++waits > 0));
      expect(waits, 2);
      expect(steps.firstWhere((s) => s.id == 'install').state, StepState.done);
    });

    test('the rider can cancel the wait', () async {
      final adb = scooter(brokenPipe, old, [fresh]);
      late Operation op;
      op = install(adb, (stop) async {
        expect(stop(), isFalse);
        op.cancel();
        return !stop();
      });
      final steps = await finish(op);
      expect(steps.firstWhere((s) => s.id == 'install').state, StepState.cancelled);
      expect(steps.firstWhere((s) => s.id == 'launch').state, StepState.waiting);
    });

    test('an answer the installer did give is a failure at once', () async {
      var waits = 0;
      final adb = scooter(const InstallFailure('Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]'), old, [fresh]);
      final steps = await finish(install(adb, (stop) async => ++waits > 0));
      expect(waits, 0);
      expect(steps.firstWhere((s) => s.id == 'install').detail, kInstallKeyDiffers);
    });

    test('a link that was never there is a failure at once', () async {
      var waits = 0;
      final adb = scooter(const AdbFailure('Not connected to the scooter.', linkWasUp: false), old, [fresh]);
      final steps = await finish(install(adb, (stop) async => ++waits > 0));
      expect(waits, 0);
      expect(steps.firstWhere((s) => s.id == 'install').state, StepState.failed);
    });

    test('without the build in the APK there is nothing to compare, so it fails as before', () async {
      var waits = 0;
      final steps = await finish(install(scooter(brokenPipe, old, [fresh]), (stop) async => ++waits > 0, build: null));
      expect(waits, 0);
      expect(steps.firstWhere((s) => s.id == 'install').state, StepState.failed);
    });
  });

  test('once every byte is sent the install step says it is installing, with no frozen 100 %', () async {
    final adb = _SlowInstall();
    final seen = <(double?, String?)>[];
    final op = installOps(adb, '/c/o.apk', makeHome: false);
    final done = op.run().forEach((steps) {
      final s = steps.firstWhere((s) => s.id == 'install');
      if (s.state == StepState.running) seen.add((s.progress, s.detail));
    });
    await done;
    expect(seen, containsAllInOrder([(0.5, null), (null, 'Installing on the scooter…')]));
    expect(seen.any((s) => s.$1 == 1.0), isFalse);
    expect(op.steps.firstWhere((s) => s.id == 'install').detail, isNull, reason: 'the note goes once it is installed');
  });

  test('making OpenDash the home screen runs the install\'s own home step, then starts it through the home screen', () async {
    final adb = FakeAdb(answers: {'cmd package set-home-activity': 'Success', 'am start': 'Status: ok'});
    final steps = await finish(makeHomeOps(adb));
    expect(adb.log, [
      'cmd package set-home-activity in.abhijithvijayan.opendash/.MainActivity',
      'dumpsys power | grep mWakefulness=',
      'input keyevent KEYCODE_WAKEUP',
      'am force-stop in.abhijithvijayan.opendash',
      'am start -a android.intent.action.MAIN -c android.intent.category.HOME',
    ]);
    expect(steps.map((s) => s.label), ['Make OpenDash the home screen', 'Start OpenDash']);
    expect(steps.every((s) => s.state == StepState.done), isTrue);
  });

  test('a refused home screen fails that operation, and nothing is started', () async {
    final adb = FakeAdb(answers: {'cmd package set-home-activity': 'Error: Component not found'});
    final steps = await finish(makeHomeOps(adb));
    expect(steps.first.state, StepState.failed);
    expect(adb.log.any((c) => c.startsWith('am start')), isFalse);
  });

  test('every step records how long it took, and a failure what the adb layer said', () async {
    final op = Operation('t', [
      (OpStep('a', 'A'), (s, ch) async {}),
      (OpStep('b', 'B'), (s, ch) async => throw const AdbFailure('Lost the connection to the scooter.', cause: 'connection_lost: SocketTimeoutException: timeout')),
    ]);
    final steps = await finish(op);
    expect(steps.every((s) => s.took != null), isTrue);
    expect(steps.last.detail, 'Lost the connection to the scooter.');
    expect(steps.last.cause, 'connection_lost: SocketTimeoutException: timeout');
  });
}

class _Silent extends FakeAdb {
  int disconnects = 0;
  @override
  Future<ShellReply> shell(String cmd) => Completer<ShellReply>().future;
  @override
  Future<void> disconnect() async => disconnects++;
}

class _SlowInstall extends FakeAdb {
  @override
  Future<void> install(String apkPath, List<String> options, {void Function(int sent, int total)? onProgress}) async {
    onProgress?.call(5, 10);
    await pumpEventQueue();
    onProgress?.call(10, 10);
    await pumpEventQueue();
  }
}
