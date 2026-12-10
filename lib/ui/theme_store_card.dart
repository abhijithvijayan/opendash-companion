import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/theme_store.dart';
import 'make_theme_screen.dart';
import 'open_pack_screen.dart';
import 'sources_screen.dart';

/// Create a wallpaper theme, open a theme someone shared, or browse themes.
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
            key: const ValueKey('make-own'),
            leading: const Icon(Icons.wallpaper_rounded),
            title: const Row(
              children: [
                Expanded(
                  child: Text(
                    'Create a wallpaper theme',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                SizedBox(width: 8),
                _BetaTag(),
              ],
            ),
            subtitle: const Text(
              'Create a new theme with a Balanced or Photo First layout. Classic and Apex stay untouched.',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => open(
              MakeThemeScreen(
                onConnect: onConnect,
                onManageScooter: onManageScooter,
              ),
              name: 'make-theme',
            ),
          ),
          ListTile(
            key: const ValueKey('open-pack'),
            leading: const Icon(Icons.file_open_outlined),
            title: const Text('Open a theme file'),
            subtitle: const Text('An .odtheme someone gave you'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => open(const OpenPackScreen()),
          ),
          ListTile(
            key: const ValueKey('theme-sources'),
            leading: const Icon(Icons.travel_explore_rounded),
            title: const Text('Browse themes'),
            subtitle: Text(
              updates == 0
                  ? 'OpenDash gallery and theme sources'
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
