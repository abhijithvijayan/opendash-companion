import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/ratings/theme_ratings.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/scooter/rating_handoff.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/state/theme_store.dart' show scooterKeyProvider;

import 'fake_adb.dart';
import 'state_test.dart' show make;

void main() {
  final key = '7' * 64;

  test('the pair id is HMAC-SHA-256 of the phone secret over the scooter key', () {
    expect(pairVoterId('secret-a', key), 'd952e5e0398a8460dd36b0e1d0f0c7fe11663f6fc8a0642bd6d0be8909ff0e9d');
    expect(pairVoterId('secret-a', key), pairVoterId('secret-a', key), reason: 'one id per phone and scooter');
    expect(pairVoterId('secret-b', key), isNot(pairVoterId('secret-a', key)), reason: 'another phone, another pair');
    expect(pairVoterId('secret-a', '8' * 64), isNot(pairVoterId('secret-a', key)), reason: 'another scooter, another pair');
  });

  test('the rated themes are the server\'s list', () {
    final a = readRatingsAnswer({
      'ratings': {
        'wild-mood': {'average': 4.5, 'count': 2},
        'nova': {'average': 3, 'count': 1},
      },
      'themes': ['classic', 'wild-mood'],
    });
    expect(a.rated, {'classic', 'wild-mood'});
    expect(a.summaries.keys, ['wild-mood']);
    expect(readRatingsAnswer({'ratings': {'apex': {'average': 4, 'count': 1}}}).rated, {'apex'});
    expect(kThemeRatingProofBits, 18);
  });

  test('accepts.json carries the scooter rating key', () {
    final a = parseAccepts(jsonEncode({'v': 1, 'auto': true, 'installed': 1, 'skipped': 0, 'themeRatings': 2, 'ratingKey': key}))!;
    expect((a.themeRatings, a.ratingKey), (2, key));
    expect(parseAccepts(jsonEncode({'v': 1, 'auto': true, 'installed': 1, 'skipped': 0, 'ratingKey': 'short'}))!.ratingKey, isNull);
  });

  test('OpenDash\'s pairing answer, with the ids to merge', () {
    const request = 'r';
    expect(parseRatingPairResult({'v': 1, 'request': 'r', 'paired': true, 'merge': ['a' * 64, 'bad']}, request)?.merge, ['a' * 64]);
    expect(parseRatingPairResult({'v': 1, 'request': 'r', 'paired': true}, request)?.merge, isEmpty);
    expect(parseRatingPairResult({'v': 1, 'request': 'other', 'paired': true}, request), isNull);
  });

  test('a v 2 pairing hands over the pair id and reads what waits to be merged', () async {
    final voter = pairVoterId('s', key);
    final adb = FakeAdb();
    adb.beforeShell = (cmd) async {
      if (cmd.startsWith('mv ') && cmd.contains('theme-rating-pair-pending.json')) {
        final pending = jsonDecode(utf8.decode(adb.pushedBytes['$kOpenDashInbox/theme-rating-pair-pending.json.part']!)) as Map;
        expect(pending['v'], 2);
        expect(pending['voter'], voter);
        adb.files['$kOpenDashInbox/theme-rating-pair-result.json'] =
            jsonEncode({'v': 1, 'request': pending['request'], 'paired': true, 'merge': ['c' * 64]});
      }
    };
    final result = await pairThemeRatingIdentity(adb, voter, poll: Duration.zero);
    expect(result?.merge, ['c' * 64]);
    await tellRatingsMerged(adb, voter, ['c' * 64]);
    expect(jsonDecode(utf8.decode(adb.pushedBytes['$kOpenDashInbox/theme-rating-merged.json.part']!)),
        {'v': 1, 'voter': voter, 'merged': ['c' * 64]});
  });

  test('an answer that comes after the quick looks is still taken, and the wait is said', () async {
    final voter = pairVoterId('s', key);
    final adb = FakeAdb();
    var waiting = 0;
    final result = await pairThemeRatingIdentity(adb, voter, request: 'r1', poll: Duration.zero, slow: Duration.zero, tries: 2,
        onWaiting: () {
      waiting++;
      // The rider unlocks: OpenDash answers.
      adb.files['$kOpenDashInbox/theme-rating-pair-result.json'] = jsonEncode({'v': 1, 'request': 'r1', 'paired': true});
    });
    expect(result?.paired, isTrue);
    expect(waiting, 1);
    expect(adb.log.where((l) => l.startsWith('pull ')), hasLength(3));
  });

  test('the wait ends when the scooter is gone', () async {
    final adb = FakeAdb();
    var looks = 0;
    final result = await pairThemeRatingIdentity(adb, pairVoterId('s', key),
        poll: Duration.zero, slow: Duration.zero, goOn: () => ++looks < 3);
    expect(result, isNull);
    expect(adb.log.where((l) => l.startsWith('pull ')), hasLength(2));
  });

  test('an answer to another request is not this one\'s', () async {
    final adb = FakeAdb();
    adb.files['$kOpenDashInbox/theme-rating-pair-result.json'] = jsonEncode({'v': 1, 'request': 'old', 'paired': true});
    expect(await pairThemeRatingIdentity(adb, pairVoterId('s', key), request: 'new', poll: Duration.zero, slow: Duration.zero, slowTries: 1), isNull);
  });

  test('linking is remembered per scooter: a second visit does not link again', () async {
    final c = await make();
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    final pairs = c.read(ratingPairProvider.notifier);
    await pairs.ensure();
    final key = c.read(scooterKeyProvider)!;
    // A test scooter has no genuine OpenDash: linking fails, and is not tried again by itself.
    expect(c.read(ratingPairProvider)[key], RatingPair.failed);
    await pairs.ensure();
    expect(c.read(ratingPairProvider)[key], RatingPair.failed);
  });
}
