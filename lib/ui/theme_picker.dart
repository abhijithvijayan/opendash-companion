import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/ids.dart';
import '../scooter/operations.dart';
import '../scooter/theme_handoff.dart';
import '../state/providers.dart';
import 'actions.dart';

/// The theme the rider tapped here; null while they haven't.
class ThemePick extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String id) => state = id;
}

final themePickProvider = NotifierProvider<ThemePick, String?>(ThemePick.new);

class ThemePicker extends ConsumerWidget {
  const ThemePicker({super.key, required this.status, required this.nextBuild, required this.enabled});
  final ScooterStatus status;

  /// The OpenDash an install or update from here would put on, if known.
  final int? nextBuild;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final beta = ref.watch(betaChannelProvider);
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
    final name = themeName(shown);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Dashboard theme', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          // One row that scrolls sideways, the next theme peeking in at the
          // edge: the whole catalogue stacked in rows pushed Install off the
          // first screen of a new rider.
          LayoutBuilder(builder: (context, box) {
            final width = (box.maxWidth - 12) / 2.3;
            return SingleChildScrollView(
              key: const ValueKey('theme-row'),
              scrollDirection: Axis.horizontal,
              // Kept inside the card: the next tile is cut at its edge.
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (i, th) in themes.indexed) ...[
                  if (i > 0) const SizedBox(width: 12),
                  SizedBox(
                    width: width,
                    child: _Tile(
                      theme: th,
                      selected: th.id == shown,
                      onTap: () => ref.read(themePickProvider.notifier).set(th.id),
                    ),
                  ),
                ],
              ]),
            );
          }),
          const SizedBox(height: 10),
          Text(
            !installed
                ? 'OpenDash starts with $name. You can change it later on the scooter, in Settings, Display.'
                : themeToSend(status, picked, beta: beta, build: build) == null
                    ? 'Updates keep the theme in use unless you pick another here.'
                    : 'OpenDash switches to $name with the next install or update${canApply ? ', or now' : ''}.',
            style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (canApply) ...[
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              key: const ValueKey('apply-theme'),
              onPressed: enabled ? () => applyTheme(context, ref, picked, viaHome: status.openDashIsHome) : null,
              icon: const Icon(Icons.palette_outlined),
              label: Text('Use $name now'),
            ),
          ],
        ]),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.theme, required this.selected, required this.onTap});
  final DashTheme theme;
  final bool selected;
  final VoidCallback onTap;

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
