import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ratings/theme_ratings.dart';
import '../scooter/known_apps.dart';
import '../state/providers.dart';
import '../state/theme_store.dart' show scooterKeyProvider;

/// Stars for the theme in use, on the theme's own card: links this phone's
/// vote with the scooter's OpenDash first (once per scooter while the app
/// runs).
class ThemeRatingCard extends ConsumerStatefulWidget {
  const ThemeRatingCard({
    super.key,
    required this.themeId,
    required this.themeName,
  });

  final String themeId, themeName;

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _capable) ref.read(ratingPairProvider.notifier).ensure();
    });
  }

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
    ref.watch(connectionProvider.select((c) => c.status));
    final key = ref.watch(scooterKeyProvider);
    final pair = key == null ? null : ref.watch(ratingPairProvider)[key];
    final capable = _capable;
    final pairing = pair == RatingPair.pairing || (capable && pair == null);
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
                pairing
                    ? 'Getting ready to rate… (this can take a few seconds)'
                    : capable
                    ? "Couldn't link this phone with OpenDash on the scooter, so it can't rate yet."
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
}
