import 'dart:convert';
import 'dart:io';

import '../adb/adb.dart';
import 'operations.dart' show askOpenDashToLook;
import 'ids.dart';
import 'inbox_handoff.dart';

final _voter = RegExp(r'^[0-9a-f]{64}$');
const _result = '$kOpenDashInbox/theme-rating-pair-result.json';

/// What OpenDash said to a pairing: paired, and (to a v 2 pairing) the ids
/// it voted as before, whose votes still have to move to the pair's.
typedef RatingPairResult = ({bool paired, List<String> merge});

/// What OpenDash wrote back for [request]; null when it is not that.
RatingPairResult? parseRatingPairResult(Object? value, String request) {
  if (value is! Map ||
      value['v'] != 1 ||
      value['request'] != request ||
      value['paired'] != true) {
    return null;
  }
  final merge = value['merge'];
  return (
    paired: true,
    merge: [
      if (merge is List)
        for (final id in merge.take(32))
          if (id is String && _voter.hasMatch(id)) id,
    ],
  );
}

/// Gives the verified OpenDash the rating id it is to vote as, over the adb
/// inbox, and waits for it to confirm. [v] 2: the id of this scooter and
/// phone (`pairVoterId`); 1, for an OpenDash before that: the phone's own.
Future<RatingPairResult?> pairThemeRatingIdentity(
  Adb adb,
  String voter, {
  int v = 2,
  Duration poll = const Duration(milliseconds: 400),
  int tries = 30,
}) async {
  if (!_voter.hasMatch(voter)) return null;
  final request = newThemeRequestId();
  try {
    await adb.shell('rm -f $_result');
    await stageInboxFile(
      adb,
      'theme-rating-pair-pending.json',
      jsonEncode({'v': v, 'request': request, 'voter': voter}),
    );
    await askOpenDashToLook(adb);
    final work = await Directory.systemTemp.createTemp('opendash-rating-pair-');
    try {
      final local = File('${work.path}/result.json');
      for (var i = 0; i < tries; i++) {
        await Future<void>.delayed(poll);
        try {
          await adb.pull(_result, local.path);
          final result = parseRatingPairResult(
            jsonDecode(await local.readAsString()),
            request,
          );
          if (result != null) return result;
        } catch (_) {
          // OpenDash has not read the request yet.
        }
      }
      return null;
    } finally {
      await work.delete(recursive: true).catchError((_) => work);
    }
  } catch (_) {
    return null;
  }
}

/// Tells OpenDash the server merged [merged] into [voter]: it stops keeping
/// them to merge itself.
Future<void> tellRatingsMerged(
  Adb adb,
  String voter,
  List<String> merged,
) async {
  if (merged.isEmpty) return;
  await stageInboxFile(
    adb,
    'theme-rating-merged.json',
    jsonEncode({'v': 1, 'voter': voter, 'merged': merged}),
  );
  await askOpenDashToLook(adb);
}
