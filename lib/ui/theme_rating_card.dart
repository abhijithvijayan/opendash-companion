import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ratings/theme_ratings.dart';
import '../scooter/known_apps.dart';
import '../state/providers.dart';
import '../state/theme_store.dart' show scooterKeyProvider;

/// Stars for the theme in use, on the theme's own card: links this phone's
/// vote with the scooter's OpenDash first (once per scooter while the app
/// runs). Where it can't be rated, says why instead.
class ThemeRatingCard extends ConsumerStatefulWidget {
  const ThemeRatingCard({
    super.key,
    required this.themeId,
    required this.themeName,
    this.gallery = true,
  });

  final String themeId, themeName;

  /// Whether the theme is one of the gallery's: false for the rider's own
  /// (a photo, a file).
  final bool gallery;

  @override
  ConsumerState<ThemeRatingCard> createState() => _ThemeRatingCardState();
}

class _ThemeRatingCardState extends ConsumerState<ThemeRatingCard> {
  int _draft = 0;
  String? _status;
  bool _statusIsError = false;

  @override
  void didUpdateWidget(covariant ThemeRatingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.themeId != widget.themeId) {
      _draft = 0;
      _status = null;
      _statusIsError = false;
    }
  }


  /// Why the theme can't be rated, or null when it can.
  String? _unrateable(bool enabled, ThemeRatingsState ratings) {
    if (!enabled) return "This version of the app can't rate themes.";
    if (!widget.gallery) return 'Only themes from the gallery can be rated.';
    if (ratings.rated.contains(widget.themeId)) return null;
    if (ratings.loading) return 'Checking whether this theme can be rated…';
    if (ratings.error != null) {
      return "Couldn't check whether this theme can be rated. Check the phone's internet connection, then tap Try again.";
    }
    return "This theme can't be rated yet.";
  }

  static String _pairFailed(PairFailure? why) => switch (why) {
    PairFailure.noAnswer =>
      "OpenDash on the scooter didn't answer. It answers while the scooter is unlocked and stopped: unlock it, then tap Try again.",
    PairFailure.notReady =>
      'The scooter is busy or not connected. Wait until it is connected and nothing is running, then tap Try again.',
    PairFailure.error =>
      'The link to the scooter broke while linking. Reconnect to the scooter, then tap Try again.',
    PairFailure.tooOld || PairFailure.notGenuine =>
      'Update OpenDash on the scooter to rate themes from this phone.',
    null =>
      "Couldn't link this phone with OpenDash on the scooter. Reconnect to the scooter, then tap Try again.",
  };

  bool get _capable {
    final status = ref.read(connectionProvider).status;
    return status?.openDashSigner == SignerCheck.genuine &&
        (status?.accepts?.themeRatings ?? 0) >= 1;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final ratings = ref.watch(themeRatingsProvider);
    final enabled = ref.watch(themeRatingsEnabledProvider);
    final why = _unrateable(enabled, ratings);
    if (why != null) return _explained(t, why, ratings);
    ref.watch(connectionProvider.select((c) => c.status));
    final key = ref.watch(scooterKeyProvider);
    final pair = key == null ? null : ref.watch(ratingPairProvider)[key];
    final capable = _capable;
    final waiting = pair == RatingPair.waiting;
    final pairing =
        waiting || pair == RatingPair.pairing || (capable && pair == null);
    if (capable && pair == null) {
      // Once the theme is known to be rateable: on the first frame, or once
      // the ratings have loaded.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(ratingPairProvider.notifier).ensure();
      });
    }
    final paired = pair == RatingPair.paired;
    final previous = ratings.votes[widget.themeId];
    final selected = _draft == 0 ? (previous ?? 0) : _draft;
    return Padding(
        key: const ValueKey('theme-rating'),
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Rate ${widget.themeName}',
              style: t.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Tap the stars, then Submit. You can change your rating any time.',
              style: t.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              children: [
                for (var star = 1; star <= 5; star++)
                  IconButton(
                    // Five fit in a row on the narrowest phone.
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    tooltip: '$star ${star == 1 ? 'star' : 'stars'}',
                    onPressed: ratings.submitting || !paired
                        ? null
                        : () => setState(() {
                            _draft = star;
                            _status = null;
                            _statusIsError = false;
                          }),
                    icon: Icon(
                      star <= selected
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                    ),
                    color: cs.primary,
                  ),
              ],
            ),
            Text(
              previous == null ? 'Your rating' : 'Your rating: $previous/5',
              style: t.textTheme.bodySmall,
            ),
            if (ratings.submitting || _status != null) ...[
              const SizedBox(height: 4),
              Text(
                ratings.submitting ? 'Saving your rating…' : _status!,
                style: t.textTheme.bodySmall?.copyWith(
                  color: _statusIsError ? cs.error : cs.onSurfaceVariant,
                ),
              ),
            ],
            if (pairing || !paired) ...[
              const SizedBox(height: 4),
              Text(
                waiting
                    ? 'Waiting for OpenDash on the scooter. Unlock the scooter and keep it stopped: rating opens by itself.'
                    : pairing
                    ? 'Getting ready to rate… (this can take a few seconds)'
                    : capable
                    ? _pairFailed(ref.read(ratingPairProvider.notifier).why(key!))
                    : 'Update OpenDash on the scooter to rate themes from this phone.',
                style: t.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
              if (!pairing && capable)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => ref
                        .read(ratingPairProvider.notifier)
                        .ensure(retry: true),
                    icon: const Icon(Icons.link_rounded),
                    label: const Text('Try again'),
                  ),
                ),
            ],
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: selected == 0 || ratings.submitting || !paired
                    ? null
                    : () async {
                        final error = await ref
                            .read(themeRatingsProvider.notifier)
                            .rate(widget.themeId, selected);
                        if (!context.mounted) return;
                        setState(() {
                          _statusIsError = error != null;
                          _status = error ?? 'Rating saved.';
                          if (error == null) _draft = 0;
                        });
                      },
                icon: ratings.submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded),
                label: Text(
                  ratings.submitting
                      ? 'Sending…'
                      : previous == null
                      ? 'Submit rating'
                      : 'Update rating',
                ),
              ),
            ),
          ],
        ),
    );
  }

  Widget _explained(ThemeData t, String why, ThemeRatingsState ratings) {
    if (!ratings.loading) {
      // Logged once per theme; never a theme of the rider's own by its id.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(themeRatingsEnabledProvider)) {
          ref
              .read(themeRatingsProvider.notifier)
              .noteUnrated(widget.themeId, gallery: widget.gallery);
        }
      });
    }
    final retry = ref.read(themeRatingsEnabledProvider) &&
        widget.gallery &&
        !ratings.loading &&
        ratings.error != null;
    return Padding(
      key: const ValueKey('theme-rating'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Theme ratings',
            style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            why,
            key: const ValueKey('theme-rating-why'),
            style: t.textTheme.bodySmall?.copyWith(
              color: t.colorScheme.onSurfaceVariant,
            ),
          ),
          if (retry)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () =>
                    ref.read(themeRatingsProvider.notifier).refresh(),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Try again'),
              ),
            ),
        ],
      ),
    );
  }
}
