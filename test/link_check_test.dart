import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/theme_send.dart';

import 'fake_adb.dart';
import 'state_test.dart' show make;

void main() {
  late Directory dir;
  late AppLog log;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('link-check-');
    log = AppLog(File('${dir.path}/companion.log'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(FakeAdb, ConnectionNotifier)> connected({
    int deadProbes = 0,
    ConnectOutcome redial = ConnectOutcome.ok,
  }) async {
    var probes = 0;
    final adb = FakeAdb(answers: const {
      'pm path com.olaelectric.hmiclient': 'package:/x.apk',
    });
    final c = await make(adb: adb, log: log);
    final conn = c.read(connectionProvider.notifier);
    await conn.connect('10.1.1.5');
    adb.dials = 0;
    adb.beforeShell = (cmd) async {
      if (cmd == 'echo ok' && probes++ < deadProbes) {
        throw const AdbFailure('Lost the connection to the scooter.', cause: 'connection_lost: socket closed');
      }
    };
    adb.onConnect = (_) => redial;
    return (adb, conn);
  }

  test('a live link is used as it is', () async {
    final (adb, conn) = await connected();
    expect(await conn.ensureLink(), isNull);
    expect(adb.dials, 0);
  });

  test('a dead link is dialled again once and used when it answers', () async {
    final (adb, conn) = await connected(deadProbes: 1);
    expect(await conn.ensureLink(), isNull);
    expect(adb.dials, 1);
    expect(log.read(), contains('dead before a send: probe: connection_lost: socket closed'));
    expect(log.read(), contains('answered again'));
  });

  test('a link that stays dead says why, for the log', () async {
    final (adb, conn) = await connected(deadProbes: 1, redial: ConnectOutcome.unreachable);
    expect(await conn.ensureLink(), 'reconnect: unreachable');
    expect(adb.dials, 1);
    expect(log.read(), contains('could not reach scooter again: reconnect: unreachable'));
  });

  test('before an install: a live link is used as it is', () async {
    final (adb, conn) = await connected();
    expect(await conn.relink(), isNull);
    expect(adb.dials, 0);
  });

  test('before an install: a link OpenDash\'s restart dropped is brought back', () async {
    // As at 16:19 in a rider's log: dead right after OpenDash was installed,
    // and answering again a few tries later.
    final (adb, conn) = await connected(deadProbes: 1);
    var tries = 0;
    adb.onConnect = (_) => ++tries < 3 ? ConnectOutcome.unreachable : ConnectOutcome.ok;
    expect(await conn.relink(), isNull);
    expect(adb.dials, 3);
    expect(log.read(), contains('dead before an install'));
    expect(log.read(), contains('scooter is back'));
  });

  test('before an install: a link that stays dead gives up in time, saying why', () async {
    final (_, conn) = await connected(deadProbes: 100, redial: ConnectOutcome.unreachable);
    final clock = Stopwatch()..start();
    expect(await conn.relink(within: const Duration(milliseconds: 200)), 'reconnect: no answer in 0 s');
    expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('a send on a link that stays dead fails with Reconnect and its cause', () async {
    final (adb, conn) = await connected(deadProbes: 5, redial: ConnectOutcome.unreachable);
    final step = OpStep('send', 'Send to the scooter');
    var sent = false;
    await expectLater(
      sendOverLiveLink(conn, step, () async => sent = true, failure: 'other'),
      throwsA(isA<StepError>().having((e) => e.message, 'message', kLostScooter)),
    );
    expect(sent, isFalse);
    expect(step.cause, 'reconnect: unreachable');
    expect(
      adb.log.where((l) => l.startsWith('mkdir') || l.contains('pending')),
      isEmpty,
    );
  });

  test('a link that drops during the send fails with Reconnect', () async {
    final (_, conn) = await connected();
    final step = OpStep('send', 'Send to the scooter');
    await expectLater(
      sendOverLiveLink(
        conn,
        step,
        () async => throw const AdbFailure('Lost the connection to the scooter.', cause: 'connection_lost: reset'),
        failure: 'other',
      ),
      throwsA(isA<StepError>().having((e) => e.message, 'message', kLostScooter)),
    );
    expect(step.cause, 'connection_lost: reset');
  });

  test('another failure keeps its own message', () async {
    final (_, conn) = await connected();
    final step = OpStep('send', 'Send to the scooter');
    await expectLater(
      sendOverLiveLink(conn, step, () async => throw StateError('refused folder'), failure: 'other'),
      throwsA(isA<StepError>().having((e) => e.message, 'message', 'other')),
    );
    expect(step.cause, 'StateError');
  });
}
