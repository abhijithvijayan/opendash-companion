import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../releases/release.dart';
import '../ratings/theme_ratings.dart';
import '../scooter/catalog.dart';
import '../scooter/ids.dart';
import '../scooter/known_apps.dart';
import '../scooter/theme_handoff.dart';
import '../state/official_build.dart';
import '../state/providers.dart';
import 'notice_cards.dart';
import 'scooter_preview_screen.dart';
import 'theme_picker.dart';
import 'theme_send.dart' show offersWallpaperRemoval, removeOldWallpapers;
import 'theme_store_card.dart';
import 'unofficial_card.dart';
import 'widgets.dart';

class ThemesScreen extends ConsumerStatefulWidget {
  const ThemesScreen({
    super.key,
    required this.onConnect,
    required this.onConnectForEdit,
    required this.onManageForEdit,
    required this.onManageScooter,
    this.bottomNavigationBar,
  });

  /// Opens the existing connection flow and returns here when it succeeds.
  final Future<void> Function() onConnect;
  final Future<void> Function() onConnectForEdit;
  final Future<void> Function() onManageForEdit;
  final VoidCallback onManageScooter;
  final Widget? bottomNavigationBar;

  @override
  ConsumerState<ThemesScreen> createState() => _ThemesScreenState();
}

class _ThemesScreenState extends ConsumerState<ThemesScreen> {
  @override
  Widget build(BuildContext context) {
    final onConnect = widget.onConnect;
    final onConnectForEdit = widget.onConnectForEdit;
    final onManageForEdit = widget.onManageForEdit;
    final onManageScooter = widget.onManageScooter;
    final bottomNavigationBar = widget.bottomNavigationBar;
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final connection = ref.watch(connectionProvider);
    final status = connection.status;
    final ratings = ref.watch(themeRatingsProvider);
    final beta = ref.watch(betaChannelProvider);
    final release = switch (ref.watch(openDashReleaseProvider).value) {
      ReleaseFound(:final release) => release,
      _ => null,
    };
    final build = math.max(
      math.max(
        CompanionCatalog.openDashBuild(ref.read(prefsProvider)),
        status?.trustedBuild ?? 0,
      ),
      release?.build ?? 0,
    );
    final gallery = [
      for (final e in CompanionCatalog.themes)
        if (e['id'] == kDefaultTheme ||
            themeOffered(e['id']! as String, beta: beta, build: build))
          DashTheme.fromEntry(e),
    ];
    final picked = ref.watch(themePickProvider);
    final selected = gallery.any((theme) => theme.id == picked)
        ? picked!
        : kDefaultTheme;
    final handsOver =
        takesHandoffs(release?.build) || takesHandoffs(status?.trustedBuild);
    // A copy signed with another key gets none of the list's themes.
    final offers = ref.watch(catalogOffersProvider);

    return Scaffold(
      bottomNavigationBar: bottomNavigationBar,
      appBar: AppBar(
        title: const Text('Themes'),
        actions: [
          if (ref.watch(themeRatingsEnabledProvider))
            IconButton(
              tooltip: 'Refresh theme ratings',
              onPressed: ratings.loading
                  ? null
                  : () => ref.read(themeRatingsProvider.notifier).refresh(),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: ListView(
        key: const ValueKey('themes-screen-list'),
        padding: EdgeInsets.fromLTRB(
          20,
          8,
          20,
          bottomNavigationBar == null ? 32 : 112,
        ),
        children: [
          const NoticeCards(),
          MakeThemeHero(onConnect: onConnectForEdit, onManageScooter: onManageForEdit),
          const SizedBox(height: 16),
          if (connection.connected && status != null) ...[
            Card(
              child: ListTile(
                leading: Icon(Icons.link_rounded, color: cs.primary),
                title: const Text('Connected to your scooter'),
                subtitle: Text(connection.host ?? ''),
                trailing: TextButton(
                  onPressed: onManageScooter,
                  child: const Text('Manage'),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // Choosing, sending and rating come first: what the rider came for.
            if (!offers)
              const UnofficialCompanionCard()
            else if (handsOver) ...[
              ThemePicker(
                status: status,
                nextBuild: release?.build,
                enabled: !connection.busy,
                gallery: true,
              ),
            ] else
              Notice(
                icon: Icons.system_update_alt_rounded,
                color: cs.tertiary,
                title: 'Update OpenDash to use dashboard themes',
                body: status.openDashInstalled
                    ? 'This OpenDash is too old for themes. Update it on the Scooter tab, then come back here.'
                    : 'Install OpenDash on the Scooter tab first, then come back here to pick its theme.',
                actions: [
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                    onPressed: onManageScooter,
                    child: Text(status.openDashInstalled ? 'Update OpenDash' : 'Install OpenDash'),
                  ),
                ],
              ),
            if (status.openDashSigner == SignerCheck.genuine)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('see-scooter-screen'),
                  onPressed: connection.busy
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ScooterPreviewScreen(),
                          ),
                        ),
                  icon: const Icon(Icons.connected_tv_rounded),
                  label: const Text('See the scooter screen (parked only)'),
                ),
              ),
            const SectionLabel('Get more themes'),
            ThemeStoreCard(
              onConnect: onConnectForEdit,
              onManageScooter: onManageForEdit,
            ),
            if (offersWallpaperRemoval(status)) ...[
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: Icon(Icons.hide_image_outlined, color: cs.primary),
                  title: const Text('Remove an old wallpaper'),
                  subtitle: const Text(
                    'A picture an older version of this app put under Classic or Apex. OpenDash restarts with Classic.',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: connection.busy
                      ? null
                      : () => removeOldWallpapers(context, ref),
                ),
              ),
            ],
            const SizedBox(height: 16),
          ] else if (!offers) ...[
            const UnofficialCompanionCard(),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('themes-connect'),
              onPressed: connection.busy ? null : onConnect,
              icon: const Icon(Icons.cable_rounded),
              label: const Text('Connect to your scooter'),
            ),
            const SectionLabel('Get more themes'),
            ThemeStoreCard(
              onConnect: onConnectForEdit,
              onManageScooter: onManageForEdit,
            ),
            const SizedBox(height: 16),
          ] else ...[
            Text(
              'Choose a dashboard theme',
              style: t.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Tap one to pick it. OpenDash starts with it when you install or update it from this phone.',
              style: t.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            ThemeGallery(
              themes: gallery,
              selected: selected,
              onSelected: (id) => ref.read(themePickProvider.notifier).set(id),
              ratings: ratings.summaries,
              showRatings: ref.watch(themeRatingsEnabledProvider),
              ratingsLoading: ratings.loading,
              ratingsError: ratings.error != null,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('themes-connect'),
              onPressed: connection.busy ? null : onConnect,
              icon: const Icon(Icons.cable_rounded),
              label: const Text('Connect to your scooter'),
            ),
            const SizedBox(height: 6),
            Text(
              'Once connected, come back here to send a theme or rate the one you use.',
              style: t.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SectionLabel('Get more themes'),
            ThemeStoreCard(
              onConnect: onConnectForEdit,
              onManageScooter: onManageForEdit,
            ),
            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}
