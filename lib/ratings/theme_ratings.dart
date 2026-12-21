import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../releases/release.dart' show kUserAgent;
import '../adb/adb.dart';
import '../scooter/catalog.dart';
import '../scooter/ids.dart';
import '../scooter/inbox_handoff.dart' show newThemeRequestId;
import '../scooter/known_apps.dart' show SignerCheck;
import '../scooter/rating_handoff.dart';
import '../state/prefs.dart';
import '../state/providers.dart';
import '../state/theme_store.dart' show scooterKeyProvider;
import '../usage/companion_usage.dart' show usageProofAsync;

/// The server's work for a vote or a merge (`server/usage`, RATING_BITS).
const kThemeRatingProofBits = 18;
final _ratingIdPattern = RegExp(r'^[0-9a-f]{64}$');

String _randomHex() {
  final random = Random.secure();
  return List<String>.generate(
    32,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// The rating id of this phone and the scooter whose rating key is
/// [ratingKey]: HMAC-SHA-256 under this phone's [secret]. OpenDash cannot
/// make it (it never sees the secret), and it says nothing of the secret or
/// the scooter's own id; the same phone and scooter always get the same one.
String pairVoterId(String secret, String ratingKey) => Hmac(
  sha256,
  utf8.encode(secret),
).convert(utf8.encode('opendash-rating-pair-v1:$ratingKey')).toString();

/// What `/v1/ratings` answered: the themes that may be rated (the server's
/// `themes`; from a server that does not say, those it has summaries of)
/// and the summaries of those.
({Set<String> rated, Map<String, ThemeRatingSummary> summaries})
readRatingsAnswer(Map body) {
  final summaries = <String, ThemeRatingSummary>{};
  for (final entry in (body['ratings'] as Map).entries) {
    if (entry.key is! String) continue;
    final summary = ThemeRatingSummary.parse(entry.value);
    if (summary != null) summaries[entry.key as String] = summary;
  }
  final listed = body['themes'];
  final rated = listed is List
      ? {
          for (final id in listed)
            if (id is String && RegExp(r'^[a-z][a-z0-9-]{0,23}$').hasMatch(id))
              id,
        }
      : summaries.keys.toSet();
  summaries.removeWhere((id, _) => !rated.contains(id));
  return (rated: rated, summaries: summaries);
}

bool get themeRatingsEnabled => themeRatingsEndpoint('ratings') != null;

/// Whether this build can rate at all ([themeRatingsEnabled]); a provider so
/// a test can stand for a build with or without the rating address.
final themeRatingsEnabledProvider = Provider<bool>((ref) => themeRatingsEnabled);

/// Why linking this phone's vote with OpenDash did not happen.
enum PairFailure {
  /// Not connected, or the scooter is busy with an operation.
  notReady,

  /// The OpenDash on the scooter is not the genuine one.
  notGenuine,

  /// The OpenDash on the scooter is too old to rate.
  tooOld,

  /// OpenDash did not pick up the request in time.
  noAnswer,

  /// Something went wrong on the way (adb, files, the phone).
  error,
}

class ThemeRatingSummary {
  const ThemeRatingSummary({required this.average, required this.count});

  final double average;
  final int count;

  static ThemeRatingSummary? parse(Object? json) {
    if (json is! Map ||
        json['average'] is! num ||
        json['count'] is! int ||
        (json['count'] as int) < 1) {
      return null;
    }
    final average = (json['average'] as num).toDouble();
    if (average < 1 || average > 5) return null;
    return ThemeRatingSummary(average: average, count: json['count'] as int);
  }
}

class ThemeRatingsState {
  const ThemeRatingsState({
    this.summaries = const {},
    this.rated = const {},
    this.votes = const {},
    this.loading = false,
    this.submitting = false,
    this.error,
  });

  final Map<String, ThemeRatingSummary> summaries;

  /// The themes the server takes a vote for: only these are offered one.
  final Set<String> rated;
  final Map<String, int> votes;
  final bool loading, submitting;
  final String? error;

  ThemeRatingsState copyWith({
    Map<String, ThemeRatingSummary>? summaries,
    Set<String>? rated,
    Map<String, int>? votes,
    bool? loading,
    bool? submitting,
    String? error,
    bool clearError = false,
  }) => ThemeRatingsState(
    summaries: summaries ?? this.summaries,
    rated: rated ?? this.rated,
    votes: votes ?? this.votes,
    loading: loading ?? this.loading,
    submitting: submitting ?? this.submitting,
    error: clearError ? null : error ?? this.error,
  );
}

final themeRatingsProvider =
    NotifierProvider<ThemeRatingsNotifier, ThemeRatingsState>(
      ThemeRatingsNotifier.new,
    );

class ThemeRatingsNotifier extends Notifier<ThemeRatingsState> {
  final _notedUnrated = <String>{};

  // Never a voter id, a pair id, a rating key or anything about the rider.
  void _log(String line) {
    if (ref.mounted) ref.read(appLogProvider).add('ratings: $line');
  }

  @override
  ThemeRatingsState build() {
    final enabled = ref.read(themeRatingsEnabledProvider);
    if (enabled) {
      unawaited(Future<void>.microtask(refresh));
    } else {
      _log("this build can't rate themes (no rating address)");
    }
    return ThemeRatingsState(
      votes: ref.read(prefsProvider).themeRatingVotes,
      loading: enabled,
    );
  }

  Future<void> refresh() async {
    final endpoint = themeRatingsEndpoint('ratings');
    if (endpoint == null) {
      if (state.loading) state = state.copyWith(loading: false);
      return;
    }
    state = state.copyWith(loading: true, clearError: true);
    try {
      final ids = [
        for (final e in CompanionCatalog.themes)
          if (e['id'] is String) e['id']! as String,
      ];
      if (ids.isEmpty) {
        _log('not loaded: the catalogue lists no themes');
        state = state.copyWith(summaries: const {}, loading: false);
        return;
      }
      final response = await ref
          .read(httpProvider)
          .get(
            endpoint.replace(queryParameters: {'themes': ids.join(',')}),
            headers: const {'user-agent': kUserAgent},
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        throw FormatException('the server answered ${response.statusCode}');
      }
      final body = jsonDecode(response.body);
      if (body is! Map || body['ratings'] is! Map) {
        throw const FormatException('the answer was not ratings');
      }
      final (:rated, :summaries) = readRatingsAnswer(body);
      _log('loaded: ${rated.length} themes take a vote, ${summaries.length} have ratings');
      if (!ref.mounted) return;
      state = state.copyWith(
        summaries: summaries,
        rated: rated,
        loading: false,
        clearError: true,
      );
      await _refreshMyRatings();
    } catch (e) {
      _log('load failed: ${e is FormatException ? e.message : e.runtimeType}');
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: 'Theme ratings could not be loaded.',
      );
    }
  }

  Future<String?> rate(String theme, int stars) async {
    final endpoint = themeRatingsEndpoint('rating');
    if (endpoint == null || !ref.read(themeRatingsEnabledProvider)) {
      _log("vote not sent: this build can't rate themes");
      return "This version of the app can't rate themes.";
    }
    if (!state.rated.contains(theme)) {
      _log('vote not sent: $theme is not in the server\'s rated list');
      return 'Only themes from the gallery can be rated.';
    }
    if (stars < 1 || stars > 5) return 'Choose between one and five stars.';
    if (state.submitting) return 'A rating is already being sent.';

    state = state.copyWith(submitting: true, clearError: true);
    String? voter;
    try {
      final prefs = ref.read(prefsProvider);
      voter = await voterNow();
      final vote = jsonEncode({'theme': theme, 'stars': stars, 'voter': voter});
      final nonce = await usageProofAsync(vote, bits: kThemeRatingProofBits);
      final response = await ref
          .read(httpProvider)
          .post(
            endpoint,
            headers: const {
              'content-type': 'application/json',
              'user-agent': kUserAgent,
            },
            body: jsonEncode({'vote': vote, 'n': nonce}),
          )
          .timeout(const Duration(seconds: 20));
      _log('vote of $stars stars for $theme: the server answered ${response.statusCode}');
      if (response.statusCode != 204) {
        return response.statusCode == 429
            ? 'Too many rating requests. Try again in a minute.'
            : 'The server did not accept this rating.';
      }
      final votes = {...prefs.themeRatingVotes, theme: stars};
      await prefs.setThemeRatingVotes(votes);
      if (!ref.mounted) return null;
      state = state.copyWith(votes: votes);
      unawaited(refresh());
      return null;
    } catch (e) {
      _log('vote of $stars stars for $theme failed: ${e.runtimeType}');
      if (voter != null) {
        await _refreshMyRatings(voter: voter);
        if (ref.mounted && state.votes[theme] == stars) {
          _log('the vote for $theme had reached the server');
          return null;
        }
      }
      return 'Could not send the rating. Check your connection and try again.';
    } finally {
      if (ref.mounted) state = state.copyWith(submitting: false);
    }
  }

  /// The id votes from this phone go out as: that of this phone and the
  /// connected scooter (or the one last paired, when none is connected),
  /// else this phone's own.
  Future<String> voterNow() async {
    final prefs = ref.read(prefsProvider);
    final accepts = ref.read(connectionProvider).status?.accepts;
    final key = (accepts?.themeRatings ?? 0) >= 2 ? accepts?.ratingKey : null;
    final pairKey = key ?? prefs.lastRatingKey;
    if (pairKey != null && _ratingIdPattern.hasMatch(pairKey)) {
      return pairVoterId(await _secret(prefs), pairKey);
    }
    return _ratingId(prefs);
  }

  /// The pairing requests OpenDash has not answered yet, by the id asked for.
  final _pairRequests = <String, String>{};

  /// Links this phone's vote with the connected genuine OpenDash: one id
  /// for the pair, which OpenDash votes as too. The ids either voted as
  /// before are merged into it on the server from here (this phone is the
  /// one online); OpenDash keeps its own until told they are. An older
  /// OpenDash (ratings 1) is given this phone's own id, as it always was.
  /// Null once linked, else why not.
  ///
  /// [onWaiting]: OpenDash has not answered at once, as when the scooter is
  /// locked; the wait goes on while the scooter stays connected. A request
  /// left unanswered is asked again as it was by the next try.
  Future<PairFailure?> pairWithOpenDash(
    Adb adb, {
    void Function()? onWaiting,
    Duration poll = const Duration(milliseconds: 400),
    Duration slow = const Duration(seconds: 2),
  }) async {
    final connection = ref.read(connectionProvider);
    final accepts = connection.status?.accepts;
    final PairFailure? not = !connection.connected || connection.busy
        ? PairFailure.notReady
        : connection.status?.openDashSigner != SignerCheck.genuine
        ? PairFailure.notGenuine
        : (accepts?.themeRatings ?? 0) < 1
        ? PairFailure.tooOld
        : null;
    if (not != null) {
      _log('pairing not started: ${not.name}');
      return not;
    }
    Future<RatingPairResult?> ask(String voter, int v) async {
      final request = _pairRequests[voter] ??= newThemeRequestId();
      final clock = Stopwatch()..start();
      final result = await pairThemeRatingIdentity(
        adb,
        voter,
        v: v,
        request: request,
        poll: poll,
        slow: slow,
        onWaiting: () {
          _log('pairing: no answer yet (the scooter may be locked or moving), still waiting');
          onWaiting?.call();
        },
        goOn: () => ref.mounted && ref.read(connectionProvider).connected,
      );
      if (result == null) {
        _log('pairing failed: OpenDash did not answer in ${clock.elapsed.inSeconds} s');
      } else {
        _pairRequests.remove(voter);
      }
      return result;
    }

    try {
      final prefs = ref.read(prefsProvider);
      final key = accepts!.ratingKey;
      if (accepts.themeRatings! < 2 || key == null) {
        _log('pairing started (v1)');
        final voter = await _ratingId(prefs);
        final result = await ask(voter, 1);
        if (result == null) return PairFailure.noAnswer;
        _log('pairing ok (v1)');
        if (ref.mounted) await _refreshMyRatings(voter: voter);
        return null;
      }
      _log('pairing started (v2)');
      final voter = pairVoterId(await _secret(prefs), key);
      final result = await ask(voter, 2);
      if (result == null) return PairFailure.noAnswer;
      await prefs.setLastRatingKey(key);
      final waiting = [...result.merge];
      final own = prefs.themeRaterId;
      final mergeOwn = !prefs.themeRaterOwnMerged &&
          own != null &&
          _ratingIdPattern.hasMatch(own);
      if (mergeOwn) waiting.add(own);
      final merged = <String>[];
      for (final previous in waiting) {
        if (previous == voter) continue;
        if (await _merge(voter, previous)) merged.add(previous);
      }
      if (mergeOwn && merged.contains(own)) await prefs.setThemeRaterOwnMerged();
      final unmerged = waiting.where((id) => id != voter).length - merged.length;
      _log('pairing ok (v2): ${merged.length} earlier ids merged'
          '${unmerged > 0 ? ', $unmerged left for OpenDash to merge' : ''}');
      final told = [
        for (final id in merged)
          if (result.merge.contains(id)) id,
      ];
      try {
        await tellRatingsMerged(adb, voter, told);
      } catch (_) {
        // OpenDash merges them itself when it is online; nothing is lost.
      }
      if (ref.mounted) await _refreshMyRatings(voter: voter);
      return null;
    } catch (e) {
      _log('pairing failed: ${e.runtimeType}');
      return PairFailure.error;
    }
  }

  /// Logs, once per theme while the app runs, that the theme in use is not
  /// offered a vote: [gallery] false for one of the rider's own (whose id
  /// is not logged).
  void noteUnrated(String theme, {required bool gallery}) {
    final enabled = ref.read(themeRatingsEnabledProvider);
    if (!enabled || state.loading || !_notedUnrated.add(gallery ? theme : '')) return;
    _log(gallery
        ? '$theme is not in the server\'s rated list: no vote offered'
        : 'the theme in use is not from the gallery: no vote offered');
  }

  /// Moves [previous]'s votes to [voter] on the server; true once it has.
  Future<bool> _merge(String voter, String previous) async {
    final endpoint = themeRatingsEndpoint('rating/pair');
    if (endpoint == null) return false;
    try {
      final pair = jsonEncode({'voter': voter, 'previous': previous});
      final nonce = await usageProofAsync(pair, bits: kThemeRatingProofBits);
      final response = await ref
          .read(httpProvider)
          .post(
            endpoint,
            headers: const {
              'content-type': 'application/json',
              'user-agent': kUserAgent,
            },
            body: jsonEncode({'pair': pair, 'n': nonce}),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 204) {
        _log('merge: the server answered ${response.statusCode}');
      }
      return response.statusCode == 204;
    } catch (e) {
      _log('merge failed: ${e.runtimeType}');
      return false;
    }
  }

  Future<String> _secret(Prefs prefs) async {
    final saved = prefs.themeRatingSecret;
    if (saved != null && _ratingIdPattern.hasMatch(saved)) return saved;
    final created = _randomHex();
    await prefs.setThemeRatingSecret(created);
    return created;
  }

  Future<void> _refreshMyRatings({String? voter}) async {
    final endpoint = themeRatingsEndpoint('my-ratings');
    if (endpoint == null) return;
    try {
      final id = voter ?? await voterNow();
      final response = await ref
          .read(httpProvider)
          .get(
            endpoint,
            headers: {'user-agent': kUserAgent, 'authorization': 'Bearer $id'},
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return;
      final body = jsonDecode(response.body);
      if (body is! Map || body['votes'] is! Map) return;
      final votes = <String, int>{};
      for (final entry in (body['votes'] as Map).entries) {
        if (entry.key is String &&
            entry.value is int &&
            entry.value >= 1 &&
            entry.value <= 5) {
          votes[entry.key as String] = entry.value as int;
        }
      }
      if (!ref.mounted) return;
      await ref.read(prefsProvider).setThemeRatingVotes(votes);
      if (ref.mounted) state = state.copyWith(votes: votes);
    } catch (_) {
      // The saved vote remains available offline; aggregates still refresh.
    }
  }

  Future<String> _ratingId(Prefs prefs) async {
    final saved = prefs.themeRaterId;
    if (saved != null && _ratingIdPattern.hasMatch(saved)) return saved;
    final created = _randomHex();
    await prefs.setThemeRaterId(created);
    return created;
  }
}

/// [waiting]: asked, and OpenDash answers once the scooter is unlocked and
/// stopped.
enum RatingPair { pairing, waiting, paired, failed }

/// Whether this phone's rating is linked with each scooter's OpenDash, by
/// scooter: kept while the app runs, so a tab switch does not link again.
class RatingPairNotifier extends Notifier<Map<String, RatingPair>> {
  @override
  Map<String, RatingPair> build() => const {};

  final _why = <String, PairFailure>{};

  /// Why linking with scooter [key] last failed, if it did.
  PairFailure? why(String key) => _why[key];

  /// Links with the connected scooter once; [retry] after a failure.
  Future<void> ensure({bool retry = false}) async {
    final key = ref.read(scooterKeyProvider);
    if (key == null) return;
    final now = state[key];
    if (now == RatingPair.failed ? !retry : now != null) return;
    state = {...state, key: RatingPair.pairing};
    final failure = await ref
        .read(themeRatingsProvider.notifier)
        .pairWithOpenDash(
          ref.read(adbProvider),
          onWaiting: () {
            if (ref.mounted) state = {...state, key: RatingPair.waiting};
          },
        );
    if (!ref.mounted) return;
    if (failure == null) {
      _why.remove(key);
    } else {
      _why[key] = failure;
    }
    state = {
      ...state,
      key: failure == null ? RatingPair.paired : RatingPair.failed,
    };
  }
}

final ratingPairProvider =
    NotifierProvider<RatingPairNotifier, Map<String, RatingPair>>(
      RatingPairNotifier.new,
    );

String themeRatingLabel(ThemeRatingSummary summary) =>
    '${summary.average.toStringAsFixed(1)} · ${summary.count}';
