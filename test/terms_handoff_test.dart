import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/channel_handoff.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/inbox_handoff.dart';
import 'package:opendash_companion/scooter/terms_handoff.dart';
import 'package:opendash_companion/scooter/theme_handoff.dart';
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

  group('on a first install, OpenDash is told on its start what follows', () {
    const accepts = '$kOpenDashInbox/accepts.json';

    Future<List<String>> starts({required bool makeHome, required bool inboxThere, bool withTheme = true}) async {
      final adb = FakeAdb(answers: {'am start': 'Status: ok'});
      await installOps(
        adb,
        '/c/o.apk',
        makeHome: makeHome,
        terms: termsHandoffStep(adb, inboxThere: inboxThere, poll: Duration.zero),
        channel: channelHandoffStep(adb, true, inboxThere: inboxThere, poll: Duration.zero),
        theme: withTheme ? themeHandoffStep(adb, 'apex', inboxThere: inboxThere, poll: Duration.zero) : null,
      ).run().last;
      return [for (final c in adb.log) if (c.startsWith('am start')) c];
    }

    test('the files written after the start, through the home screen or directly', () async {
      expect(await starts(makeHome: true, inboxThere: false), [
        'am start -a android.intent.action.MAIN -c android.intent.category.HOME --es $kHandoffExtra terms,channel,theme',
      ]);
      expect(await starts(makeHome: false, inboxThere: false, withTheme: false), [
        'am start -S -W -n $kOpenDashActivity --es $kHandoffExtra terms,channel',
      ]);
    });

    test('nothing when every file went before the start: OpenDash reads them as it starts', () async {
      expect(await starts(makeHome: true, inboxThere: true), [
        'am start -a android.intent.action.MAIN -c android.intent.category.HOME',
      ]);
    });

    test('the folder is looked for every 250 ms, for as long as before', () async {
      expect(kInboxPoll, const Duration(milliseconds: 250));
      expect(kInboxPoll * kInboxTries, const Duration(seconds: 40));
      var looks = 0;
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => cmd == '[ -f $accepts ]' ? ShellReply(output: '', exitCode: ++looks < 4 ? 1 : 0) : null,
      );
      final watch = Stopwatch()..start();
      final steps = await installOps(adb, '/c/o.apk', makeHome: true, terms: termsHandoffStep(adb, inboxThere: false)).run().last;
      expect(steps.firstWhere((s) => s.id == 'terms').state, StepState.done);
      expect(looks, 4);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)), reason: 'three misses at 250 ms, not 2 s each');
    });
  });
}
