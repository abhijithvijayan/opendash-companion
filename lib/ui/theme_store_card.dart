import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'make_theme_screen.dart';
import 'open_pack_screen.dart';

/// Ways to more themes than OpenDash carries: the rider's own picture, a
/// theme file they were given.
class ThemeStoreCard extends ConsumerWidget {
  const ThemeStoreCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open(Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    return Card(
      key: const ValueKey('theme-store'),
      child: Column(children: [
        ListTile(
          key: const ValueKey('make-own'),
          leading: const Icon(Icons.wallpaper_rounded),
          title: const Text('Make your own'),
          subtitle: const Text('Your picture under Classic or Apex, or a theme of your own'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => open(const MakeThemeScreen()),
        ),
        ListTile(
          key: const ValueKey('open-pack'),
          leading: const Icon(Icons.file_open_outlined),
          title: const Text('Open a theme file'),
          subtitle: const Text('An .odtheme someone gave you'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => open(const OpenPackScreen()),
        ),
      ]),
    );
  }
}
