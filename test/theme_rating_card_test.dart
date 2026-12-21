import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' hide ConnectionState;
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/ratings/theme_ratings.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/state/theme_store.dart' show scooterKeyProvider;
import 'package:opendash_companion/ui/theme_rating_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

final _key = '7' * 64;
final _hex64 = RegExp(r'[0-9a-f]{32,}');

ScooterStatus _status({SignerCheck signer = SignerCheck.genuine, int ratings = 2}) => ScooterStatus(
      isOlaHeadUnit: true,
      openDashVersion: '0.6.0',
      openDashBuild: 60000,
      openDashIsHome: true,
      density: 240,
      otherApps: [OtherApp(kOpenDashPackage, '0.6.0', isOpenDash: true, signer: signer)],
      accepts: OpenDashAccepts(auto: false, installed: 60000, skipped: 0, themeRatings: ratings, ratingKey: _key),
    );

ConnectionState _on(ScooterStatus s) => ConnectionState(host: '10.1.1.5', outcome: ConnectOutcome.ok, status: s);

class _Shown extends ConnectionNotifier {
  _Shown(this.shown);
  final ConnectionState shown;
  @override
  ConnectionState build() => shown;
}

class _Ratings extends ThemeRatingsNotifier {
  _Ratings(this.shown);
  final ThemeRatingsState shown;
  @override
  ThemeRatingsState build() => shown;
}

class _Pairs extends RatingPairNotifier {
  _Pairs(this.pair, this.failure);
  final RatingPair? pair;
  final PairFailure? failure;
  @override
  Map<String, RatingPair> build() => {'scooter': ?pair};
  @override
  PairFailure? why(String key) => failure;
  @override
  Future<void> ensure({bool retry = false}) async {}
}

Future<void> _card(
  WidgetTester t, {
  bool enabled = true,
  bool gallery = true,
  ThemeRatingsState ratings = const ThemeRatingsState(rated: {'apex'}),
  RatingPair? pair = RatingPair.paired,
  PairFailure? failure,
}) async {
  await t.pumpWidget(ProviderScope(
    overrides: [
      themeRatingsEnabledProvider.overrideWithValue(enabled),
      themeRatingsProvider.overrideWith(() => _Ratings(ratings)),
      ratingPairProvider.overrideWith(() => _Pairs(pair, failure)),
      connectionProvider.overrideWith(() => _Shown(_on(_status()))),
      scooterKeyProvider.overrideWithValue('scooter'),
      appLogProvider.overrideWithValue(AppLog(File('${Directory.systemTemp.createTempSync('rating-card').path}/c.log'))),
    ],
    child: MaterialApp(
      home: Scaffold(body: ThemeRatingCard(themeId: gallery ? 'apex' : 'own-1', themeName: 'Apex', gallery: gallery)),
    ),
  ));
  await t.pump();
}

void main() {
  testWidgets('a build without the rating address says so', (t) async {
    await _card(t, enabled: false);
    expect(find.text("This version of the app can't rate themes."), findsOneWidget);
    expect(find.byTooltip('1 star'), findsNothing);
  });

  testWidgets('a theme of the rider\'s own (a photo, a file) is not offered stars', (t) async {
    await _card(t, gallery: false);
    expect(find.text('Only themes from the gallery can be rated.'), findsOneWidget);
    expect(find.byTooltip('1 star'), findsNothing);
  });

  testWidgets('a gallery theme the server does not take a vote for', (t) async {
    await _card(t, ratings: const ThemeRatingsState(rated: {'classic'}));
    expect(find.text("This theme can't be rated yet."), findsOneWidget);
  });

  testWidgets('ratings that could not be loaded say what to do, with a way to try again', (t) async {
    await _card(t, ratings: const ThemeRatingsState(error: 'Theme ratings could not be loaded.'));
    expect(find.textContaining("Check the phone's internet connection"), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a rateable theme, linked: stars', (t) async {
    await _card(t);
    expect(find.text('Rate Apex'), findsOneWidget);
    expect(find.byTooltip('1 star'), findsOneWidget);
  });

  for (final (failure, says) in [
    (PairFailure.noAnswer, 'It answers while the scooter is unlocked and stopped: unlock it, then tap Try again.'),
    (PairFailure.notReady, 'Wait until it is connected and nothing is running, then tap Try again.'),
    (PairFailure.error, 'Reconnect to the scooter, then tap Try again.'),
    (PairFailure.tooOld, 'Update OpenDash on the scooter to rate themes from this phone.'),
  ]) {
    testWidgets('linking failed (${failure.name}): says what to do', (t) async {
      await _card(t, pair: RatingPair.failed, failure: failure);
      expect(find.textContaining(says), findsOneWidget);
      expect(find.textContaining('so it can\'t rate yet'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
    });
  }

  testWidgets('OpenDash has not answered yet: says to unlock, and that it opens by itself', (t) async {
    await _card(t, pair: RatingPair.waiting);
    expect(find.textContaining('Unlock the scooter and keep it stopped: rating opens by itself.'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(t.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.star_outline_rounded).first).onPressed, isNull);
  });

  group('the companion log', () {
    late Directory tmp;
    late AppLog log;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('rating-log');
      log = AppLog(File('${tmp.path}/companion.log'));
    });

    Future<ProviderContainer> make({required ScooterStatus status, Adb? adb, bool enabled = true, http.Client? client}) async {
      SharedPreferences.setMockInitialValues({});
      final p = Prefs(await SharedPreferences.getInstance());
      final c = ProviderContainer(overrides: [
        prefsProvider.overrideWithValue(p),
        adbProvider.overrideWithValue(adb ?? FakeAdb()),
        appLogProvider.overrideWithValue(log),
        themeRatingsEnabledProvider.overrideWithValue(enabled),
        connectionProvider.overrideWith(() => _Shown(_on(status))),
        if (client != null) httpProvider.overrideWithValue(client),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    void noIds() {
      final text = log.read();
      expect(text, isNot(contains(_key)));
      expect(_hex64.hasMatch(text), isFalse, reason: 'no voter, pair or rating id: $text');
    }

    test('a build that cannot rate says so once', () async {
      final c = await make(status: _status(), enabled: false);
      c.read(themeRatingsProvider);
      expect(await c.read(themeRatingsProvider.notifier).rate('apex', 4), "This version of the app can't rate themes.");
      expect(log.read(), contains("ratings: this build can't rate themes (no rating address)"));
      expect(log.read(), contains("ratings: vote not sent: this build can't rate themes"));
    });

    test('pairing with an OpenDash that is not genuine is not started, and says why', () async {
      final c = await make(status: _status(signer: SignerCheck.mismatch));
      expect(await c.read(themeRatingsProvider.notifier).pairWithOpenDash(FakeAdb()), PairFailure.notGenuine);
      expect(log.read(), contains('ratings: pairing not started: notGenuine'));
    });

    test('pairing that OpenDash never answers: failed, and why, with no ids', () async {
      final adb = FakeAdb()..beforeShell = (cmd) async => throw const SocketException('gone');
      final c = await make(status: _status(), adb: adb);
      await c.read(ratingPairProvider.notifier).ensure();
      expect(c.read(ratingPairProvider)['10.1.1.5'] ?? c.read(ratingPairProvider).values.single, RatingPair.failed);
      expect(c.read(ratingPairProvider.notifier).why(c.read(ratingPairProvider).keys.single), PairFailure.noAnswer);
      expect(log.read(), contains('ratings: pairing started (v2)'));
      expect(log.read(), contains('ratings: pairing failed: OpenDash did not answer'));
      noIds();
    });

    test('a locked scooter answers late: the wait is said, and the next try takes the answer to the same request', () async {
      final adb = FakeAdb();
      final requests = <String>[];
      var answers = false;
      adb.beforeShell = (cmd) async {
        if (cmd.startsWith('mv ') && cmd.contains('theme-rating-pair-pending.json')) {
          final pending = jsonDecode(utf8.decode(adb.pushedBytes['$kOpenDashInbox/theme-rating-pair-pending.json.part']!)) as Map;
          requests.add(pending['request'] as String);
          // A locked OpenDash answers the first request only after the phone gave up.
          if (answers) {
            adb.files['$kOpenDashInbox/theme-rating-pair-result.json'] =
                jsonEncode({'v': 1, 'request': requests.first, 'paired': true});
          }
        }
      };
      final c = await make(status: _status(), adb: adb);
      final ratings = c.read(themeRatingsProvider.notifier);
      var waited = 0;
      expect(await ratings.pairWithOpenDash(adb, onWaiting: () => waited++, poll: Duration.zero, slow: Duration.zero), PairFailure.noAnswer);
      expect(waited, 1);
      expect(log.read(), contains('ratings: pairing: no answer yet (the scooter may be locked or moving), still waiting'));
      answers = true;
      expect(await ratings.pairWithOpenDash(adb, poll: Duration.zero, slow: Duration.zero), isNull);
      expect(requests.toSet(), hasLength(1), reason: 'asked again as it was');
      expect(adb.log.where((l) => l.startsWith('rm ') && l.contains('pair-result')), isEmpty, reason: 'a late answer is never thrown away');
      noIds();
    });

    test('pairing that works logs ok, the merges in counts only, no ids', () async {
      final adb = FakeAdb();
      adb.beforeShell = (cmd) async {
        if (cmd.startsWith('mv ') && cmd.contains('theme-rating-pair-pending.json')) {
          final pending = jsonDecode(utf8.decode(adb.pushedBytes['$kOpenDashInbox/theme-rating-pair-pending.json.part']!)) as Map;
          adb.files['$kOpenDashInbox/theme-rating-pair-result.json'] =
              jsonEncode({'v': 1, 'request': pending['request'], 'paired': true, 'merge': ['c' * 64]});
        }
      };
      final c = await make(status: _status(), adb: adb);
      expect(await c.read(themeRatingsProvider.notifier).pairWithOpenDash(adb), isNull);
      expect(log.read(), contains('ratings: pairing ok (v2)'));
      noIds();
    });

    test('a theme not in the server\'s list is noted once; one of the rider\'s own never by its id', () async {
      final c = await make(status: _status());
      final n = c.read(themeRatingsProvider.notifier);
      n.state = const ThemeRatingsState(rated: {'classic'});
      n.noteUnrated('apex', gallery: true);
      n.noteUnrated('apex', gallery: true);
      n.noteUnrated('photo-of-my-street', gallery: false);
      final text = log.read();
      expect(RegExp("apex is not in the server's rated list").allMatches(text).length, 1);
      expect(text, contains('the theme in use is not from the gallery'));
      expect(text, isNot(contains('photo-of-my-street')));
    });

    test('a vote logs its stars and the server\'s answer, never the voter', () async {
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/rating')) return http.Response('', 204);
        if (req.url.path.endsWith('/ratings')) {
          return http.Response(jsonEncode({'ratings': {}, 'themes': ['apex']}), 200);
        }
        return http.Response(jsonEncode({'votes': {'apex': 4}}), 200);
      });
      final c = await make(status: _status(), client: client);
      final n = c.read(themeRatingsProvider.notifier);
      await n.refresh();
      expect(await n.rate('apex', 4), isNull);
      expect(log.read(), contains('ratings: loaded: 1 themes take a vote'));
      expect(log.read(), contains('ratings: vote of 4 stars for apex: the server answered 204'));
      noIds();
    }, skip: !themeRatingsEnabled ? 'needs --dart-define=USAGE_PING_URL=…' : false);
  });
}
