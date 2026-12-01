import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/channel_handoff.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/scooter/theme_handoff.dart';

import 'fake_adb.dart';

const _pending = '$kOpenDashInbox/channel-pending.json';
const _accepts = '$kOpenDashInbox/accepts.json';

class _PushFails extends FakeAdb {
  _PushFails() : super(answers: {'am start': 'Status: ok'});
  @override
  Future<void> push(String localPath, String remotePath, {void Function(int sent, int total)? onProgress}) async {
    log.add('push $remotePath');
    throw const AdbFailure('Lost the connection to the scooter.');
  }
}

ScooterStatus _status({bool installed = true, bool? beta, bool inbox = true}) => ScooterStatus(
      isOlaHeadUnit: true,
      openDashBuild: installed ? 2041 : null,
      accepts: installed && inbox ? OpenDashAccepts(auto: true, installed: 2041, skipped: 0, beta: beta) : null,
    );

Map<String, Object?> _sent(FakeAdb adb) =>
    jsonDecode(utf8.decode(adb.pushedBytes['$_pending.part']!)) as Map<String, Object?>;

void main() {
  group('what is shown and sent', () {
    test('stable by default; otherwise the pick here, else the channel the scooter says it is on', () {
      expect(channelShown(null, null), isFalse);
      expect(channelShown(_status(installed: false), null), isFalse);
      expect(channelShown(_status(beta: true), null), isTrue);
      expect(channelShown(_status(beta: true), false), isFalse);
      expect(channelShown(_status(beta: false), true), isTrue);
      expect(channelShown(null, true), isTrue);
    });

    test('a first install hands over beta only: stable is OpenDash\'s default', () {
      expect(channelToSend(_status(installed: false), null), isNull);
      expect(channelToSend(_status(installed: false), false), isNull);
      expect(channelToSend(_status(installed: false), true), isTrue);
    });

    test('an update hands over only a channel that differs from the scooter\'s', () {
      expect(channelToSend(_status(beta: true), null), isNull, reason: 'never resets a choice made on the scooter');
      expect(channelToSend(_status(beta: true), true), isNull);
      expect(channelToSend(_status(beta: true), false), isFalse);
      expect(channelToSend(_status(beta: false), true), isTrue);
      // An OpenDash that does not say its channel is on stable.
      expect(channelToSend(_status(), true), isTrue);
      expect(channelToSend(_status(), false), isNull);
      expect(channelToSend(_status(inbox: false), true), isTrue);
    });

    test('the payload is versioned and says nothing about the rider', () {
      expect(jsonDecode(channelPayload(true)), {'v': 1, 'beta': true, 'from': 'companion'});
      expect(jsonDecode(channelPayload(false)), {'v': 1, 'beta': false, 'from': 'companion'});
    });
  });

  group('in the install', () {
    test('with OpenDash there, it is left before the start, ahead of the theme', () async {
      final adb = FakeAdb(answers: {'am start': 'Status: ok'});
      final steps = await installOps(
        adb,
        '/c/o.apk',
        makeHome: true,
        theme: themeHandoffStep(adb, 'apex', inboxThere: true, poll: Duration.zero),
        channel: channelHandoffStep(adb, true, inboxThere: true, poll: Duration.zero),
      ).run().last;
      expect([for (final s in steps) s.id], ['screensaver', 'helper', 'stop', 'install', 'home', 'channel', 'theme', 'launch']);
      expect(steps.every((s) => s.state == StepState.done), isTrue);
      expect(_sent(adb), {'v': 1, 'beta': true, 'from': 'companion'});
      expect(adb.log, containsAllInOrder(['mv $_pending.part $_pending', 'am start -a android.intent.action.MAIN -c android.intent.category.HOME']));
    });

    test('on a first install it waits for OpenDash\'s folder after the start', () async {
      var looks = 0;
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => cmd == '[ -f $_accepts ]' ? ShellReply(output: '', exitCode: ++looks < 2 ? 1 : 0) : null,
      );
      final steps = await installOps(
        adb,
        '/c/o.apk',
        makeHome: false,
        channel: channelHandoffStep(adb, true, inboxThere: false, poll: Duration.zero),
      ).run().last;
      expect([for (final s in steps) s.id], ['screensaver', 'helper', 'stop', 'install', 'launch', 'channel']);
      expect(steps.every((s) => s.state == StepState.done), isTrue);
      expect(_sent(adb)['beta'], isTrue);
    });

    test('a failed write is a warning and never fails the install', () async {
      for (final inbox in [true, false]) {
        final adb = _PushFails();
        final op = installOps(
          adb,
          '/c/o.apk',
          makeHome: true,
          channel: channelHandoffStep(adb, true, inboxThere: inbox, poll: Duration.zero),
        );
        final steps = await op.run().last;
        expect(op.failed, isFalse, reason: 'inbox $inbox');
        final step = steps.firstWhere((s) => s.id == 'channel');
        expect(step.state, StepState.warning);
        expect(step.detail, contains('Settings, Updates'));
        expect(steps.firstWhere((s) => s.id == 'launch').state, StepState.done);
      }
    });

    test('a folder that never comes is a warning too', () async {
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => cmd == '[ -f $_accepts ]' ? ShellReply(output: '', exitCode: 1) : null,
      );
      final op = installOps(adb, '/c/o.apk', makeHome: true, channel: channelHandoffStep(adb, true, inboxThere: false, poll: Duration.zero));
      final steps = await op.run().last;
      expect(op.failed, isFalse);
      expect(steps.last.id, 'channel');
      expect(steps.last.state, StepState.warning);
      expect(adb.pushed, isEmpty);
    });
  });
}
