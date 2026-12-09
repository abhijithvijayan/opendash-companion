import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ratings/theme_ratings.dart';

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

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final ratings = ref.watch(themeRatingsProvider);
    final previous = ratings.votes[widget.themeId];
    final selected = _draft == 0 ? (previous ?? 0) : _draft;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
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
              'You can rate the theme your connected scooter is using. A random app ID keeps this one editable rating per theme.',
              style: t.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (var star = 1; star <= 5; star++)
                  IconButton(
                    tooltip: '$star ${star == 1 ? 'star' : 'stars'}',
                    visualDensity: VisualDensity.compact,
                    onPressed: ratings.submitting
                        ? null
                        : () => setState(() => _draft = star),
                    icon: Icon(
                      star <= selected
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                    ),
                    color: cs.primary,
                  ),
                const SizedBox(width: 8),
                Text(
                  previous == null ? 'Your rating' : 'Your rating: $previous/5',
                  style: t.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: selected == 0 || ratings.submitting
                    ? null
                    : () async {
                        final error = await ref
                            .read(themeRatingsProvider.notifier)
                            .rate(widget.themeId, selected);
                        if (!context.mounted) return;
                        if (error == null) {
                          setState(() => _draft = 0);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Rating saved')),
                          );
                        } else {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(error)));
                        }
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
      ),
    );
  }
}
