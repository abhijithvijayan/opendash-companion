import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/inbox_handoff.dart';

import 'fake_adb.dart';

const _request = '0123456789abcdef0123456789abcdef';

void main() {
  test('the wait says whether OpenDash has taken the send yet', () async {
    var pendingThere = true;
    final adb = FakeAdb(onShell: (cmd) {
      if (cmd.startsWith('cat ')) return ShellReply(output: '', exitCode: 1);
      if (cmd.startsWith('grep -q')) return ShellReply(output: '', exitCode: pendingThere ? 0 : 1);
      return null;
    });
    final seen = <bool>[];
    final receipt = await waitForThemeHandoffReceipt(
      adb,
      _request,
      pending: kPackPendingFile,
      onTaken: (taken) {
        seen.add(taken);
        pendingThere = false;
      },
      poll: Duration.zero,
      tries: 9,
    );
    expect(receipt, isNull);
    expect(seen, [false, true, true]);
    expect(adb.log.firstWhere((c) => c.startsWith('grep')), contains('"request":"$_request"'));
  });

  test('the default wait is about 30 s', () async {
    final adb = FakeAdb(onShell: (cmd) => ShellReply(output: '', exitCode: 1));
    final clock = Stopwatch()..start();
    await waitForThemeHandoffReceipt(adb, _request, poll: Duration.zero);
    expect(adb.log.where((c) => c.startsWith('cat ')), hasLength(60));
    expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('a stop withdraws the send only while OpenDash has not taken it', () async {
    var there = true;
    final adb = FakeAdb(onShell: (cmd) => cmd.startsWith('grep -q')
        ? ShellReply(output: '', exitCode: there ? 0 : 1)
        : null);
    expect(await withdrawPending(adb, kPackPendingFile, _request), isTrue);
    expect(adb.log.last, allOf(contains('&& rm '), endsWith('/theme-pack-pending.json')));
    there = false;
    expect(await withdrawPending(adb, kPackPendingFile, _request), isFalse);
    expect(await withdrawPending(adb, kPackPendingFile, 'not-a-request'), isFalse);
    expect(stoppedSendNote(null, false), startsWith('Stopped before'));
    expect(stoppedSendNote(_request, true), startsWith('Withdrawn'));
    expect(stoppedSendNote(_request, false), contains('may still install it'));
  });
}
