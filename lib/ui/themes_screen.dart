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
import '../state/providers.dart';
import 'notice_cards.dart';
import 'scooter_preview_screen.dart';
import 'theme_picker.dart';
import 'theme_rating_card.dart';
import 'theme_send.dart' show restoreClassicTheme;
import 'theme_store_card.dart';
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
  bool _pairingRatingId = false;
  String? _pairedHost;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_pairRatingId());
    });
  }

  Future<void> _pairRatingId() async {
    final connection = ref.read(connectionProvider);
    final host = connection.host;
    if (_pairingRatingId ||
        !connection.connected ||
        connection.busy ||
        host == null ||
        host == _pairedHost ||
        connection.status?.accepts?.themeRatings != 1 ||
        connection.status?.openDashSigner != SignerCheck.genuine) {
      return;
    }
    if (mounted) setState(() => _pairingRatingId = true);
    _pairedHost = host;
    try {
      final paired = await ref
          .read(themeRatingsProvider.notifier)
          .pairWithOpenDash(ref.read(adbProvider));
      if (!paired && mounted) {
        setState(() => _pairedHost = null);
      }
    } finally {
      if (mounted) setState(() => _pairingRatingId = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(connectionProvider, (before, after) {
      if (!after.connected) {
        if (_pairedHost != null) setState(() => _pairedHost = null);
      } else if (!after.busy) {
        unawaited(_pairRatingId());
      }
    });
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
    final activeTheme =
        status != null && status.openDashSigner == SignerCheck.genuine
        ? themeInUse(status)
        : null;

    return Scaffold(
      bottomNavigationBar: bottomNavigationBar,
      appBar: AppBar(
        title: const Text('Themes'),
        actions: [
          if (themeRatingsEnabled)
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
          const SectionLabel('Create, open, or browse themes'),
          ThemeStoreCard(
            onConnect: onConnectForEdit,
            onManageScooter: onManageForEdit,
          ),
          const SizedBox(height: 12),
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
            if (status.openDashSigner == SignerCheck.genuine && handsOver)
              Card(
                child: ListTile(
                  leading: Icon(Icons.restore_rounded, color: cs.primary),
                  title: const Text('Restore bundled Classic'),
                  subtitle: const Text(
                    'Clear any old Classic wallpaper and return to the original theme',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: connection.busy
                      ? null
                      : () => restoreClassicTheme(context, ref),
                ),
              ),
            if (status.openDashSigner == SignerCheck.genuine)
              Card(
                child: ListTile(
                  leading: Icon(Icons.connected_tv_rounded, color: cs.primary),
                  title: const Text('View live scooter screen'),
                  subtitle: const Text(
                    'Read-only capture, refreshed about every two seconds',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: connection.busy || _pairingRatingId
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ScooterPreviewScreen(),
                          ),
                        ),
                ),
              ),
            if (handsOver) ...[
              ThemePicker(
                status: status,
                nextBuild: release?.build,
                enabled: !connection.busy,
                gallery: true,
              ),
              if (themeRatingsEnabled && activeTheme != null) ...[
                ThemeRatingCard(
                  themeId: activeTheme,
                  themeName: themeName(activeTheme),
                  pairing: _pairingRatingId,
                  paired: !_pairingRatingId && _pairedHost == connection.host,
                  capable: status.accepts?.themeRatings == 1,
                  onRetryPair: () => unawaited(_pairRatingId()),
                ),
                const SizedBox(height: 12),
              ],
              const SizedBox(height: 12),
            ] else
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Notice(
                  icon: Icons.system_update_alt_rounded,
                  color: cs.tertiary,
                  title: 'Update OpenDash to use dashboard themes',
                  body: 'Themes are available once OpenDash 0.4.0-beta.1 or later is installed. You can prepare a wallpaper below.',
                  actions: [
                    TextButton(
                      onPressed: onManageScooter,
                      child: const Text('Open scooter controls'),
                    ),
                  ],
                ),
              ),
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
              'Preview the styles here. Your choice is ready for the next OpenDash install or update.',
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
              showRatings: themeRatingsEnabled,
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
              'After connecting, use the scooter tab to install or start OpenDash. You can return here to apply a theme or send a wallpaper.',
              style: t.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}
