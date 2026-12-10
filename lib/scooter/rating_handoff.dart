import 'dart:convert';
import 'dart:io';

import '../adb/adb.dart';
import 'operations.dart' show askOpenDashToLook;
import 'ids.dart';
import 'inbox_handoff.dart';

final _voter = RegExp(r'^[0-9a-f]{64}$');
const _result = '$kOpenDashInbox/theme-rating-pair-result.json';

/// Gives OpenDash Companion's private rating identity to the verified app
/// over the existing ADB inbox and waits for OpenDash to confirm it stored it.
Future<bool> pairThemeRatingIdentity(
  Adb adb,
  String voter, {
  Duration poll = const Duration(milliseconds: 400),
  int tries = 30,
}) async {
  if (!_voter.hasMatch(voter)) return false;
  final request = newThemeRequestId();
  try {
    await adb.shell('rm -f $_result');
    await stageInboxFile(
      adb,
      'theme-rating-pair-pending.json',
      jsonEncode({'v': 1, 'request': request, 'voter': voter}),
    );
    await askOpenDashToLook(adb);
    final work = await Directory.systemTemp.createTemp('opendash-rating-pair-');
    try {
      final local = File('${work.path}/result.json');
      for (var i = 0; i < tries; i++) {
        await Future<void>.delayed(poll);
        try {
          await adb.pull(_result, local.path);
          final value = jsonDecode(await local.readAsString());
          if (value is Map &&
              value['v'] == 1 &&
              value['request'] == request &&
              value['paired'] == true) {
            return true;
          }
        } catch (_) {
          // OpenDash has not read the request yet.
        }
      }
      return false;
    } finally {
      await work.delete(recursive: true).catchError((_) => work);
    }
  } catch (_) {
    return false;
  }
}
