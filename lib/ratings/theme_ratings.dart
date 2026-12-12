import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../releases/release.dart' show kUserAgent;
import '../adb/adb.dart';
import '../scooter/catalog.dart';
import '../scooter/ids.dart';
import '../scooter/known_apps.dart' show SignerCheck;
import '../scooter/rating_handoff.dart';
import '../state/prefs.dart';
import '../state/providers.dart';
import '../state/theme_store.dart' show scooterKeyProvider;
import '../usage/companion_usage.dart' show usageProofAsync;

const kThemeRatingProofBits = 22;
final _ratingIdPattern = RegExp(r'^[0-9a-f]{64}$');

bool get themeRatingsEnabled => themeRatingsEndpoint('ratings') != null;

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
    this.votes = const {},
    this.loading = false,
    this.submitting = false,
    this.error,
  });

  final Map<String, ThemeRatingSummary> summaries;
  final Map<String, int> votes;
  final bool loading, submitting;
  final String? error;

  ThemeRatingsState copyWith({
    Map<String, ThemeRatingSummary>? summaries,
    Map<String, int>? votes,
    bool? loading,
    bool? submitting,
    String? error,
    bool clearError = false,
  }) => ThemeRatingsState(
    summaries: summaries ?? this.summaries,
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
  @override
  ThemeRatingsState build() {
    final enabled = themeRatingsEnabled;
    if (enabled) unawaited(Future<void>.microtask(refresh));
    return ThemeRatingsState(
      votes: ref.read(prefsProvider).themeRatingVotes,
      loading: enabled,
    );
  }

  Future<void> refresh() async {
    final endpoint = themeRatingsEndpoint('ratings');
    if (endpoint == null) return;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final ids = [
        for (final e in CompanionCatalog.themes)
          if (e['id'] is String) e['id']! as String,
      ];
      if (ids.isEmpty) {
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
        throw const FormatException('ratings request failed');
      }
      final body = jsonDecode(response.body);
      if (body is! Map || body['ratings'] is! Map) {
        throw const FormatException('invalid ratings response');
      }
      final allowed = ids.toSet();
      final ratings = <String, ThemeRatingSummary>{};
      for (final entry in (body['ratings'] as Map).entries) {
        if (entry.key is! String || !allowed.contains(entry.key)) continue;
        final summary = ThemeRatingSummary.parse(entry.value);
        if (summary != null) ratings[entry.key as String] = summary;
      }
      if (!ref.mounted) return;
      state = state.copyWith(
        summaries: ratings,
        loading: false,
        clearError: true,
      );
      await _refreshMyRatings();
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: 'Theme ratings could not be loaded.',
      );
    }
  }

  Future<String?> rate(String theme, int stars) async {
    final endpoint = themeRatingsEndpoint('rating');
    final knownTheme = CompanionCatalog.themes.any(
      (entry) => entry['id'] == theme,
    );
    if (endpoint == null || !knownTheme) {
      return 'Theme ratings are unavailable.';
    }
    if (stars < 1 || stars > 5) return 'Choose between one and five stars.';
    if (state.submitting) return 'A rating is already being sent.';

    state = state.copyWith(submitting: true, clearError: true);
    String? voter;
    try {
      final prefs = ref.read(prefsProvider);
      voter = await _ratingId(prefs);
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
    } catch (_) {
      if (voter != null) {
        await _refreshMyRatings(voter: voter);
        if (ref.mounted && state.votes[theme] == stars) return null;
      }
      return 'Could not send the rating. Check your connection and try again.';
    } finally {
      if (ref.mounted) state = state.copyWith(submitting: false);
    }
  }

  /// Pairs this phone's identity with the connected genuine OpenDash. The
  /// capability flag keeps older scooter builds from receiving an unreadable
  /// request. Repeated pairing is safe and keeps both apps on the same id.
  Future<bool> pairWithOpenDash(Adb adb) async {
    final connection = ref.read(connectionProvider);
    if (!connection.connected ||
        connection.busy ||
        connection.status?.openDashSigner != SignerCheck.genuine ||
        connection.status?.accepts?.themeRatings != 1) {
      return false;
    }
    try {
      final prefs = ref.read(prefsProvider);
      final voter = await _ratingId(prefs);
      final paired = await pairThemeRatingIdentity(adb, voter);
      if (paired && ref.mounted) await _refreshMyRatings(voter: voter);
      return paired;
    } catch (_) {
      return false;
    }
  }

  Future<void> _refreshMyRatings({String? voter}) async {
    final endpoint = themeRatingsEndpoint('my-ratings');
    if (endpoint == null) return;
    try {
      final id = voter ?? await _ratingId(ref.read(prefsProvider));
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
      final allowed = {
        for (final entry in CompanionCatalog.themes)
          if (entry['id'] is String) entry['id']! as String,
      };
      final votes = <String, int>{};
      for (final entry in (body['votes'] as Map).entries) {
        if (entry.key is String &&
            allowed.contains(entry.key) &&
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
    final random = Random.secure();
    final created = List<String>.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await prefs.setThemeRaterId(created);
    return created;
  }
}

enum RatingPair { pairing, paired, failed }

/// Whether this phone's rating is linked with each scooter's OpenDash, by
/// scooter: kept while the app runs, so a tab switch does not link again.
class RatingPairNotifier extends Notifier<Map<String, RatingPair>> {
  @override
  Map<String, RatingPair> build() => const {};

  /// Links with the connected scooter once; [retry] after a failure.
  Future<void> ensure({bool retry = false}) async {
    final key = ref.read(scooterKeyProvider);
    if (key == null) return;
    final now = state[key];
    if (now == RatingPair.pairing || now == RatingPair.paired) return;
    if (now == RatingPair.failed && !retry) return;
    state = {...state, key: RatingPair.pairing};
    final ok = await ref
        .read(themeRatingsProvider.notifier)
        .pairWithOpenDash(ref.read(adbProvider));
    if (!ref.mounted) return;
    state = {...state, key: ok ? RatingPair.paired : RatingPair.failed};
  }
}

final ratingPairProvider =
    NotifierProvider<RatingPairNotifier, Map<String, RatingPair>>(
      RatingPairNotifier.new,
    );

String themeRatingLabel(ThemeRatingSummary summary) =>
    '${summary.average.toStringAsFixed(1)} · ${summary.count}';
