import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/scooter/channel_handoff.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/terms_handoff.dart';
import 'package:opendash_companion/state/terms.dart';

import 'fake_adb.dart';

const _pending = '$kOpenDashInbox/terms-pending.json';

class _PushFails extends FakeAdb {
  _PushFails() : super(answers: {'am start': 'Status: ok'});
  @override
  Future<void> push(String localPath, String remotePath, {void Function(int sent, int total)? onProgress}) async {
    log.add('push $remotePath');
    throw const AdbFailure('Lost the connection to the scooter.');
  }
}

void main() {
  test('the payload is the terms version and nothing about the rider', () {
    expect(jsonDecode(termsPayload()), {'v': 1, 'terms': kTermsVersion, 'from': 'companion'});
  });

  test('with OpenDash there, it is left before the start, ahead of the channel', () async {
    final adb = FakeAdb(answers: {'am start': 'Status: ok'});
    final steps = await installOps(
      adb,
      '/c/o.apk',
      makeHome: true,
      channel: channelHandoffStep(adb, true, inboxThere: true, poll: Duration.zero),
      terms: termsHandoffStep(adb, inboxThere: true, poll: Duration.zero),
    ).run().last;
    expect([for (final s in steps) s.id], ['screensaver', 'helper', 'stop', 'install', 'home', 'terms', 'channel', 'launch']);
    expect(steps.every((s) => s.state == StepState.done), isTrue);
    expect(jsonDecode(utf8.decode(adb.pushedBytes['$_pending.part']!)), {'v': 1, 'terms': kTermsVersion, 'from': 'companion'});
  });

  test('a failed write is a warning saying OpenDash will ask, and never fails the install', () async {
    final adb = _PushFails();
    final op = installOps(adb, '/c/o.apk', makeHome: true, terms: termsHandoffStep(adb, inboxThere: true, poll: Duration.zero));
    final steps = await op.run().last;
    expect(op.failed, isFalse);
    final step = steps.firstWhere((s) => s.id == 'terms');
    expect(step.state, StepState.warning);
    expect(step.detail, contains('OpenDash will ask you'));
  });
}
