import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/theme_store.dart';
import 'make_theme_screen.dart';
import 'open_pack_screen.dart';
import 'sources_screen.dart';

/// Open a theme someone shared, or browse themes from a source. Making one
/// is [MakeThemeHero], first on the Themes screen.
class ThemeStoreCard extends ConsumerWidget {
  const ThemeStoreCard({super.key, this.onConnect, this.onManageScooter});

  /// Keeps an unfinished wallpaper editor open while the rider connects.
  final Future<void> Function()? onConnect;
  final Future<void> Function()? onManageScooter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(themeUpdatesProvider).length;
    void open(Widget screen, {String? name}) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: name == null ? null : RouteSettings(name: name),
        builder: (_) => screen,
      ),
    );
    return Card(
      key: const ValueKey('theme-store'),
      child: Column(
        children: [
          ListTile(
            key: const ValueKey('open-pack'),
            leading: const Icon(Icons.file_open_outlined),
            title: const Text('Open a theme file'),
            subtitle: const Text('A theme someone sent you (.odtheme)'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => open(const OpenPackScreen()),
          ),
          ListTile(
            key: const ValueKey('theme-sources'),
            leading: const Icon(Icons.travel_explore_rounded),
            title: const Text('Theme sources'),
            subtitle: Text(
              updates == 0
                  ? 'Browse themes other riders publish'
                  : updates == 1
                  ? 'An update to send'
                  : '$updates updates to send',
            ),
            trailing: updates == 0
                ? const Icon(Icons.chevron_right_rounded)
                : Badge(
                    label: Text('$updates'),
                    child: const Icon(Icons.chevron_right_rounded),
                  ),
            onTap: () => open(const SourcesScreen()),
          ),
        ],
      ),
    );
  }
}

class _BetaTag extends StatelessWidget {
  const _BetaTag();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Text(
          'BETA',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: colors.onSecondaryContainer,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
          ),
        ),
      ),
    );
  }
}

/// First on the Themes screen, before the themes to choose from: riders
/// did not find Make a theme under them (owner, 2026-12-13).
class MakeThemeHero extends StatelessWidget {
  const MakeThemeHero({super.key, this.onConnect, this.onManageScooter});

  final Future<void> Function()? onConnect;
  final Future<void> Function()? onManageScooter;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    void make() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'make-theme'),
        builder: (_) => MakeThemeScreen(onConnect: onConnect, onManageScooter: onManageScooter),
      ),
    );
    return Card(
      key: const ValueKey('make-theme-hero'),
      color: cs.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.photo_library_rounded, color: cs.onPrimaryContainer, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Make a theme from your photos',
                    style: t.textTheme.titleLarge?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w800),
                  ),
                ),
                const _BetaTag(),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Up to eight of your photos behind the speed and battery. On the scooter, pick one and its colours come with it. Your other themes stay as they are.',
              style: t.textTheme.bodyMedium?.copyWith(color: cs.onPrimaryContainer, height: 1.4),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('make-own'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: make,
              icon: const Icon(Icons.add_photo_alternate_rounded),
              label: const Text('Make a theme'),
            ),
          ],
        ),
      ),
    );
  }
}
