import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ratings/theme_ratings.dart';
import '../scooter/ids.dart';
import '../scooter/operations.dart';
import '../scooter/theme_handoff.dart';
import '../state/providers.dart';
import '../state/theme_store.dart';
import '../scooter/known_apps.dart' show SignerCheck;
import 'actions.dart';
import 'theme_rating_card.dart';
import 'theme_send.dart';

/// The theme the rider tapped here; null while they haven't.
class ThemePick extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String id) => state = id;
}

final themePickProvider = NotifierProvider<ThemePick, String?>(ThemePick.new);

class ThemePicker extends ConsumerWidget {
  const ThemePicker({super.key, required this.status, required this.nextBuild, required this.enabled, this.gallery = false});
  final ScooterStatus status;

  /// The OpenDash an install or update from here would put on, if known.
  final int? nextBuild;
  final bool enabled;
  final bool gallery;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final beta = ref.watch(betaChannelProvider);
    final ratings = ref.watch(themeRatingsProvider);
    final installedBuild = status.openDashBuild ?? 0;
    // What is on offer goes by the newest OpenDash the scooter has or would
    // get from here.
    final build = max(installedBuild, nextBuild ?? 0);
    // A pick that went off offer (the channel changed) is as if none.
    final picked = themeKept(status, ref.watch(themePickProvider), beta: beta, build: build);
    final shown = themeShown(status, picked);
    final themes = themesOffered(status, beta: beta, build: build);
    final installed = status.openDashInstalled;
    // Only an OpenDash that has answered this app has a folder to leave it
    // in, and only one that reads a theme from it (an older one is updated
    // first), and offers it on the channel it is on: "now" sends no channel.
    final canApply = installed &&
        takesHandoffs(status.openDashBuild) &&
        status.accepts != null &&
        picked != null &&
        picked != themeInUse(status) &&
        themeOffered(picked, beta: status.accepts?.beta ?? false, build: installedBuild);
    final sendsPack = picked != null && picked != 'classic' && takesPacks(status);
    final name = themeName(shown);
    final inUse = installed ? themeInUse(status) : null;
    final reported = installed ? themeReported(status) : null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Dashboard theme', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          ThemeGallery(
            themes: themes,
            selected: shown,
            onSelected: (id) => ref.read(themePickProvider.notifier).set(id),
            horizontal: !gallery,
            ratings: ratings.summaries,
            showRatings: ref.watch(themeRatingsEnabledProvider),
            ratingsLoading: ratings.loading,
            ratingsError: ratings.error != null,
          ),
          const SizedBox(height: 10),
          Text(
            !installed
                ? 'OpenDash starts with $name. You can change it later on the scooter, in Settings, Display.'
                : !takesHandoffs(status.openDashBuild)
                    ? 'Update OpenDash on the scooter before changing its theme here.'
                    : status.accepts == null
                        ? 'Start OpenDash on the scooter once, then reconnect, to change its theme from here.'
                        : picked == themeInUse(status)
                            ? '$name is on the scooter now. Tap another theme above to change it.'
                : sendsPack && canApply
                    ? 'Tap Send: the scooter tries $name for 30 seconds. Tap Keep on the scooter to keep it, or it goes back.'
                : themeToSend(status, picked, beta: beta, build: build) == null
                    ? 'Updates keep the theme in use unless you pick another here.'
                    : 'OpenDash switches to $name with the next install or update${canApply ? ', or now' : ''}.',
            style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          // The line above says why when nothing can be sent now; the
          // button is there only when it does something.
          if (canApply) ...[
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              key: const ValueKey('apply-theme'),
              onPressed: enabled
                  ? sendsPack
                      ? () => sendGalleryTheme(context, ref, picked, scooterBuild: status.trustedBuild, beta: status.accepts?.beta ?? false)
                      : () => applyTheme(context, ref, picked, viaHome: status.openDashIsHome)
                  : null,
              icon: const Icon(Icons.palette_outlined),
              label: Text(sendsPack ? 'Send $name to scooter' : 'Use $name now'),
            ),
          ],
          // The theme in use: stars when the server takes a vote for it,
          // else why not.
          if (reported != null && status.openDashSigner == SignerCheck.genuine)
            ThemeRatingCard(
              themeId: reported,
              themeName: inUse == null ? 'this theme' : themeName(inUse),
              gallery: inUse != null,
            ),
        ]),
      ),
    );
  }
}

/// The preview gallery shared by the connected picker and the Themes tab.
class ThemeGallery extends StatelessWidget {
  const ThemeGallery({
    super.key,
    required this.themes,
    required this.selected,
    required this.onSelected,
    this.horizontal = false,
    this.ratings = const {},
    this.showRatings = false,
    this.ratingsLoading = false,
    this.ratingsError = false,
  });

  final List<DashTheme> themes;
  final String selected;
  final ValueChanged<String> onSelected;
  final bool horizontal;
  final Map<String, ThemeRatingSummary> ratings;
  final bool showRatings, ratingsLoading, ratingsError;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final width = horizontal ? (box.maxWidth - 12) / 2.3 : (box.maxWidth - 12) / 2;
      final tiles = [
        for (final theme in themes)
          SizedBox(
            width: width,
            child: ThemeTile(
              theme: theme,
              selected: theme.id == selected,
              onTap: () => onSelected(theme.id),
              rating: ratings[theme.id],
              showRating: showRatings,
              ratingsLoading: ratingsLoading,
              ratingsError: ratingsError,
            ),
          ),
      ];
      if (!horizontal) return Wrap(spacing: 12, runSpacing: 12, children: tiles);
      return SingleChildScrollView(
        key: const ValueKey('theme-row'),
        scrollDirection: Axis.horizontal,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (i, tile) in tiles.indexed) ...[
            if (i > 0) const SizedBox(width: 12),
            tile,
          ],
        ]),
      );
    });
  }
}

class ThemeTile extends StatelessWidget {
  const ThemeTile({
    super.key,
    required this.theme,
    required this.selected,
    required this.onTap,
    this.rating,
    this.showRating = false,
    this.ratingsLoading = false,
    this.ratingsError = false,
  });
  final DashTheme theme;
  final bool selected;
  final VoidCallback onTap;
  final ThemeRatingSummary? rating;
  final bool showRating, ratingsLoading, ratingsError;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: ValueKey('theme-${theme.id}'),
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? cs.primary : cs.outlineVariant, width: selected ? 2 : 1),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: 5 / 3,
                // A theme newer than this app has no preview here: its name
                // stands in.
                child: Image.asset(
                  'assets/themes/${theme.id}.png',
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    key: const ValueKey('theme-placeholder'),
                    color: cs.surfaceContainerHighest,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      theme.name,
                      textAlign: TextAlign.center,
                      style: t.textTheme.titleMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(theme.name, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
              Icon(
                selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                size: 20,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
            ]),
            if (showRating) ...[
              const SizedBox(height: 2),
              if (rating != null)
                Row(children: [
                  Icon(Icons.star_rounded, size: 16, color: cs.tertiary),
                  const SizedBox(width: 3),
                  Flexible(child: Text(themeRatingLabel(rating!), style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
                ])
              else
                Text(
                  ratingsLoading ? 'Loading ratings…' : ratingsError ? 'Ratings unavailable' : 'No ratings yet',
                  style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
            ],
            if (theme.blurb case final blurb? when blurb.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(blurb, style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ],
          ]),
        ),
      ),
    );
  }
}
