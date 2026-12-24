import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide StepState;

import '../adb/adb.dart';
import '../releases/release.dart';
import '../scooter/channel_handoff.dart';
import '../scooter/firmware_block_status.dart';
import '../scooter/ids.dart';
import '../scooter/known_apps.dart';
import '../scooter/operations.dart';
import '../state/notices.dart';
import '../state/official_build.dart';
import '../state/providers.dart';
import 'about_screen.dart';
import 'actions.dart';
import 'install_app.dart';
import 'unofficial_card.dart';
import 'low_memory_card.dart';
import 'release_notes_sheet.dart';
import 'theme_picker.dart';
import '../scooter/theme_handoff.dart';
import 'report_actions.dart';
import 'update_alerts.dart';
import 'update_notices.dart';
import 'notice_cards.dart';
import 'widgets.dart';

/// "Release channel": which OpenDash releases this app installs and offers,
/// and its own. Shown as the scooter's channel until the rider sets it here.
class BetaUpdatesTile extends ConsumerWidget {
  const BetaUpdatesTile({super.key, this.status, required this.handsOver});
  final ScooterStatus? status;

  /// The next install or update can tell OpenDash the channel. When not, the
  /// choice still picks what this app offers, and promises nothing else.
  final bool handsOver;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final picked = ref.watch(betaPickProvider);
    final scooterStatus = status;
    final on = scooterStatus == null ? (picked ?? false) : channelShown(scooterStatus, picked);
    final send = scooterStatus != null && scooterStatus.openDashInstalled && handsOver ? channelToSend(scooterStatus, picked) : null;
    // An OpenDash that answers this app but names no channel is on stable.
    final now = scooterStatus != null && scooterStatus.openDashInstalled && scooterStatus.accepts != null ? scooterStatus.accepts!.beta ?? false : null;
    final muted = t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant);
    final selector = SizedBox(
      width: double.infinity,
      child: SegmentedButton<bool>(
        key: const ValueKey('beta-updates'),
        segments: const [
          ButtonSegment(value: false, label: Text('Stable')),
          ButtonSegment(value: true, label: Text('Beta')),
        ],
        selected: {on},
        showSelectedIcon: false,
        onSelectionChanged: (v) => ref.read(betaPickProvider.notifier).set(v.first),
      ),
    );
    if (scooterStatus == null) {
      return Card(
        child: ExpansionTile(
          // Material rules an open tile off with a line above and below;
          // inside a card they read as stray bars (owner, 2026-12-22).
          shape: const Border(),
          collapsedShape: const Border(),
          title: const Text('Release channel'),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          children: [
            selector,
            const SizedBox(height: 6),
            Text(on ? 'Test builds for this app and the next scooter install.' : 'Tested releases for this app and the next scooter install.', style: muted),
          ],
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Release channel', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (now != null) ...[
            const SizedBox(height: 2),
            Text('This scooter is on ${now ? 'Beta' : 'Stable'}.', style: muted),
          ],
          const SizedBox(height: 12),
          selector,
          const SizedBox(height: 10),
          Text(
            [
              on
                  ? 'Beta gets test builds early. They may have bugs.'
                  : 'Stable gets tested releases only. A scooter on a beta stays on it until a newer stable comes out.',
              'This also picks the updates for this app.',
              if (send != null) 'The scooter switches to ${send ? 'Beta' : 'Stable'} with the next install or update.',
            ].join(' '),
            style: muted,
          ),
        ]),
      ),
    );
  }
}

class MakeHomeNotifier extends Notifier<bool> {
  @override
  bool build() => ref.read(prefsProvider).makeHome;

  Future<void> set(bool v) async {
    state = v;
    await ref.read(prefsProvider).setMakeHome(v);
  }
}

final makeHomeProvider = NotifierProvider<MakeHomeNotifier, bool>(MakeHomeNotifier.new);

class ScooterScreen extends ConsumerWidget {
  const ScooterScreen({super.key, this.asRoute = false, this.bottomNavigationBar, this.onOpenThemes});

  /// Opens the Themes tab: the one place themes are chosen, sent and rated.
  final VoidCallback? onOpenThemes;

  /// Theme editing can open the existing scooter controls above itself when
  /// OpenDash still needs installing or starting.
  final bool asRoute;
  final Widget? bottomNavigationBar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conn = ref.watch(connectionProvider);
    final status = conn.status;
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final bottomPadding = bottomNavigationBar == null ? 20.0 : 100.0;

    // This screen lives in the Connect tab. Back disconnects and returns that
    // tab to its connection form; it does not pop the app's home route.
    return PopScope(
      canPop: asRoute,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || asRoute) return;
        ref.read(connectionProvider.notifier).disconnect();
      },
      child: Scaffold(
        bottomNavigationBar: bottomNavigationBar,
        appBar: AppBar(
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Your scooter', maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(conn.host ?? '',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
          actions: [
            IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: conn.busy
                  ? null
                  : () {
                      ref.invalidate(openDashReleaseProvider);
                      ref.read(connectionProvider.notifier).refresh();
                    },
            ),
            IconButton(
              key: const ValueKey('scooter-about'),
              tooltip: 'About',
              icon: const Icon(Icons.info_outline_rounded),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AboutScreen())),
            ),
            if (!asRoute)
              IconButton(
                key: const ValueKey('scooter-disconnect'),
                tooltip: 'Switch scooter',
                icon: const Icon(Icons.link_off_rounded),
                onPressed: (ref.watch(operationProvider)?.running ?? false)
                    ? null
                    : () => ref.read(connectionProvider.notifier).disconnect(),
              ),
          ],
        ),
        body: switch (status) {
          null when conn.busy => const Center(child: CircularProgressIndicator()),
          null => ListView(
              padding: EdgeInsets.fromLTRB(20, 20, 20, bottomPadding),
              children: [_Lost(host: conn.host, error: conn.error, starting: conn.outcome == ConnectOutcome.busy, canSwitch: !asRoute)],
            ),
          ScooterStatus(isOlaHeadUnit: false) => ListView(
              padding: EdgeInsets.fromLTRB(20, 20, 20, bottomPadding),
              children: [Notice(
                icon: Icons.block_rounded,
                color: cs.error,
                title: "This isn't an Ola head unit",
                body: "The stock dashboard isn't installed on ${conn.host}, so this app won't change anything on it. "
                    'Check that you picked your scooter, not another device on the network.',
                actions: [
                  if (!asRoute)
                    FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                      onPressed: () => ref.read(connectionProvider.notifier).disconnect(),
                      child: const Text('Choose another'),
                    ),
                ],
              )],
            ),
          final s => _Body(
            onOpenThemes: onOpenThemes ?? (asRoute ? () => Navigator.of(context).popUntil((r) => r.isFirst) : null),
            status: s,
            lost: !conn.connected,
            host: conn.host,
            error: conn.error,
            canSwitch: !asRoute,
            bottomPadding: bottomNavigationBar == null ? 32 : 112,
          ),
        },
      ),
    );
  }
}

/// The theme here is only named: it is chosen, sent and rated on the Themes
/// tab, one place for themes whichever way the rider came.
class _ThemesLink extends ConsumerWidget {
  const _ThemesLink({required this.status, required this.onOpen});
  final ScooterStatus status;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = themeName(themeShown(status, ref.watch(themePickProvider)));
    return Card(
      child: ListTile(
        key: const ValueKey('open-themes'),
        leading: Icon(Icons.palette_outlined, color: Theme.of(context).colorScheme.primary),
        title: Text('Dashboard theme: $name'),
        subtitle: Text(status.openDashInstalled
            ? 'Choose, send or rate themes, or make your own'
            : 'OpenDash starts with $name. Choose another before installing.'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onOpen,
      ),
    );
  }
}

class _Lost extends ConsumerWidget {
  const _Lost({required this.host, this.error, this.starting = false, this.canSwitch = true});
  final String? host;
  final String? error;
  final bool canSwitch;

  /// The scooter answers, but Android on it isn't up yet.
  final bool starting;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Notice(
          icon: starting ? Icons.hourglass_top_rounded : Icons.wifi_off_rounded,
          color: starting ? Theme.of(context).colorScheme.tertiary : Theme.of(context).colorScheme.error,
          title: starting ? "The scooter isn't ready yet" : 'Lost the connection to the scooter',
          body: error ??
              (starting
                  ? 'It is still starting up. Wait a moment, then tap Reconnect.'
                  : 'Check that the scooter is switched on and the phone is still on the same Wi-Fi or hotspot, then tap Reconnect.'),
          actions: [
            if (host != null)
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: () => ref.read(connectionProvider.notifier).connect(host!),
                child: const Text('Reconnect'),
              ),
            if (canSwitch)
              TextButton(
                onPressed: () => ref.read(connectionProvider.notifier).disconnect(),
                child: const Text('Switch scooter'),
              ),
          ],
        );
}

class _Body extends ConsumerWidget {
  const _Body(
      {required this.status, required this.lost, required this.host, required this.bottomPadding, this.error, this.onOpenThemes, this.canSwitch = true});
  final VoidCallback? onOpenThemes;
  final bool canSwitch;
  final ScooterStatus status;
  final bool lost;
  final String? host;
  final String? error;
  final double bottomPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final enabled = ref.watch(actionsEnabledProvider);
    final check = ref.watch(openDashReleaseProvider);
    final latest = switch (check.value) { ReleaseFound(:final release) => release, _ => null };
    // A theme or channel chosen here reaches only an OpenDash that reads it:
    // the one installed, or the one on offer. Older ones show neither choice.
    final handsOver = takesHandoffs(latest?.build) || takesHandoffs(status.trustedBuild);
    final installed = status.openDashInstalled;
    // A copy signed by another key: its build says nothing about updates.
    final unofficial = status.openDashSigner == SignerCheck.mismatch;

    final manualInstall = OutlinedButton.icon(
      onPressed: enabled ? () => installFromFile(context, ref, release: latest) : null,
      icon: const Icon(Icons.folder_open_rounded),
      label: const Text('Install from a file'),
    );
    final skipped = ref.watch(skippedOpenDashProvider);
    final openDashOffered = installed &&
        !unofficial &&
        latest != null &&
        (status.stagedBuild == latest.build && latest.build > status.openDashBuild! ||
            offerUpdate(latest, installedBuild: status.openDashBuild, skippedBuild: skipped));
    final op = ref.watch(operationProvider);
    final sendingByItself = op != null && op.background && op.running;
    final lookupFailed = check is AsyncData && (check.value is CheckFailed || check.value is ReleaseMissing);

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(openDashReleaseProvider);
        ref.invalidate(companionReleaseProvider);
        await ref.read(connectionProvider.notifier).refresh();
      },
      child: ListView(
        // Built whole, so a notice's Review can scroll to an app far down.
        scrollCacheExtent: const ScrollCacheExtent.pixels(10000),
        padding: EdgeInsets.fromLTRB(20, 8, 20, bottomPadding),
        children: [
          if (lost) ...[_Lost(host: host, error: error, canSwitch: canSwitch), const SizedBox(height: 8)],
          const NoticeCards(),
          LowMemoryCard(active: enabled && !lost),
          const _BackgroundSend(),
          _StatusCard(status: status, latest: latest, canSwitch: canSwitch && !lost),
          if (unofficial)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Notice(
                key: const ValueKey('opendash-unofficial'),
                icon: Icons.gpp_maybe_rounded,
                color: cs.error,
                title: status.foreignOpenDashName != null
                    ? '"${status.foreignOpenDashName}" is in OpenDash\'s place'
                    : "This OpenDash isn't the official one",
                body: "${status.foreignOpenDashName != null ? "It is another app under OpenDash's name on Android. " : ''}"
                    "It isn't signed with OpenDash's release key, so it didn't come from OpenDash's releases and "
                    "can't be updated from here. Unless you built it yourself, remove it and install OpenDash again."
                    "${latest != null ? '' : check.isLoading ? '\n\nLooking for the latest release…' : "\n\nCouldn't find the latest release to install. Check the internet connection."}",
                actions: [
                  FilledButton(
                    key: const ValueKey('install-official'),
                    style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, minimumSize: const Size(0, 44)),
                    onPressed: enabled && latest != null ? () => installFromGitHub(context, ref, latest, update: false) : null,
                    child: const Text('Install official OpenDash'),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: cs.error),
                    onPressed: enabled ? () => uninstallOpenDash(context, ref) : null,
                    child: const Text('Remove OpenDash'),
                  ),
                ],
              ),
            ),
          if (installed && !unofficial) const UpdateAlertsCard(afterOptOut: false),
          if (installed && !unofficial)
            OpenDashUpdateNotice(
              installedBuild: status.openDashBuild!,
              // Also while a send runs by itself: Install now stops it.
              onUpdate: enabled || sendingByItself ? (r) => installNow(context, ref, r) : null,
              onSend: status.accepts != null && enabled ? (r) => sendNowFromCard(context, ref, r) : null,
              staged: latest != null && status.stagedBuild == latest.build && latest.build > status.openDashBuild!,
              autoOn: status.accepts?.auto ?? false,
            ),
          // With OpenDash up to date, this app's update is the next thing to
          // do; with one for OpenDash, it is offered once that is done.
          if (installed && !openDashOffered) const CompanionUpdateNotice(),
          switch (check) {
            AsyncData(value: CheckFailed(:final why)) => Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Notice(
                  icon: Icons.cloud_off_rounded,
                  color: cs.tertiary,
                  title: installed ? "Couldn't check for updates" : "Couldn't find an OpenDash download",
                  body: '$why You can still install from an APK on your phone.',
                  actions: [manualInstall, TextButton(onPressed: () => ref.invalidate(openDashReleaseProvider), child: const Text('Retry'))],
                ),
              ),
            AsyncData(value: ReleaseMissing()) => Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Notice(
                    icon: Icons.inventory_2_outlined,
                    title: 'No OpenDash release found',
                    body: 'You can download an APK yourself or choose one already on your phone.',
                    actions: [manualInstall]),
              ),
            _ => const SizedBox.shrink(),
          },
          const SectionLabel('OpenDash'),
          // Before a first install the choice comes first; once installed,
          // what the rider came for (update, start) stays on top.
          if (!installed && handsOver && onOpenThemes != null) ...[_ThemesLink(status: status, onOpen: onOpenThemes!), const SizedBox(height: 16)],
          // Before a first install, Install is what the rider came for: the
          // stock dashboard is running anyway.
          if (!installed && latest != null) ...[
            FilledButton.icon(
              onPressed: enabled ? () => installFromGitHub(context, ref, latest, update: false) : null,
              icon: const Icon(Icons.download_rounded),
              label: Text('Install OpenDash ${latest.version}'),
            ),
            Padding(
              key: const ValueKey('install-how'),
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
              child: Text(kInstallHow, style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
          ],
          if (!installed && !lookupFailed) manualInstall,
          if (installed) ...[
            FilledButton.icon(
              onPressed: enabled ? () => launchOpenDash(context, ref, viaHome: status.openDashIsHome) : null,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Start OpenDash'),
            ),
            const SizedBox(height: 10),
            // A version skipped has no card: it can still be installed here.
            if (!unofficial && latest != null && latest.build > status.openDashBuild! && !openDashOffered) ...[
              OutlinedButton.icon(
                onPressed: enabled ? () => installNow(context, ref, latest) : null,
                icon: const Icon(Icons.system_update_rounded),
                label: Text('Update to ${latest.version}'),
              ),
              const SizedBox(height: 10),
            ],
            if (!status.openDashIsHome) ...[
              OutlinedButton.icon(
                key: const ValueKey('make-home'),
                onPressed: enabled ? () => makeOpenDashHome(context, ref) : null,
                icon: const Icon(Icons.home_rounded),
                label: const Text('Make OpenDash the home screen'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
                child: Text('OpenDash is installed, but the stock dashboard still comes up when the scooter starts.',
                    style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ),
            ],
            // Themes and their rating one tap from the top, not under the settings.
            if (handsOver && onOpenThemes != null) ...[_ThemesLink(status: status, onOpen: onOpenThemes!), const SizedBox(height: 10)],
          ],
          if (latest != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => showReleaseNotes(context, latest), child: Text("What's new in ${latest.version}")),
            ),
          const SectionLabel('If something goes wrong'),
          Text(
            installed
                ? 'Blank or stuck screen? Try these from the top. Each one asks first; use them only while the scooter is parked.'
                : 'The stock dashboard is what runs now. If its screen is blank or stuck, start it again here.',
            style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          if (installed) ...[
            OutlinedButton.icon(
              onPressed: enabled ? () => restartOpenDash(context, ref, viaHome: status.openDashIsHome) : null,
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Restart OpenDash'),
            ),
            const SizedBox(height: 10),
          ],
          // Keep a direct stock-dashboard recovery path available even when
          // OpenDash is the selected home app.
          OutlinedButton.icon(
            onPressed: enabled
                ? () => launchStockDash(context, ref, viaHome: !status.openDashIsHome)
                : null,
            icon: const Icon(Icons.dashboard_customize_outlined),
            label: const Text('Start the stock dashboard'),
          ),
          if (installed) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: enabled ? () => rebootScooter(context, ref) : null,
              icon: const Icon(Icons.power_settings_new_rounded),
              label: const Text('Restart the scooter'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
              child: Text('After a restart, wait until the scooter has finished starting, then tap Reconnect.',
                  style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
          ],
          const SectionLabel('Settings'),
          BetaUpdatesTile(status: status, handsOver: handsOver),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
            child: Text('When installing or updating',
                style: t.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
          ),
          Card(
            child: SwitchListTile(
              value: ref.watch(makeHomeProvider),
              onChanged: (v) => ref.read(makeHomeProvider.notifier).set(v),
              title: const Text('Make OpenDash the home screen'),
              subtitle: const Text('It opens instead of the stock dashboard when the scooter starts.'),
            ),
          ),
          if (installed) ...[
            const SizedBox(height: 16),
            // Only the same build: Android refuses an older one, and a
            // beta can be ahead of the newest stable release.
            if (!unofficial && latest != null && latest.build == status.openDashBuild!) ...[
              OutlinedButton.icon(
                onPressed: enabled ? () => installFromGitHub(context, ref, latest, update: false) : null,
                icon: const Icon(Icons.restart_alt_rounded),
                label: Text('Reinstall ${latest.version}'),
              ),
              const SizedBox(height: 10),
            ],
            if (!lookupFailed) ...[manualInstall, const SizedBox(height: 10)],
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: cs.error, side: BorderSide(color: cs.error.withValues(alpha: 0.5))),
              onPressed: enabled ? () => uninstallOpenDash(context, ref) : null,
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Uninstall OpenDash'),
            ),
          ],
          // The list's apps (OpenAuto, OpenPlay) would be offered after OpenDash.
          if (!ref.watch(catalogOffersProvider)) ...[
            const SizedBox(height: 16),
            const UnofficialCompanionCard(),
          ],
          const SectionLabel('Other apps on the scooter'),
          Text(
            "Apps added to the scooter besides its own software. Remove any you don't recognise or trust.",
            style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          _OtherApps(apps: status.otherApps, enabled: enabled),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('install-an-app'),
            onPressed: enabled ? () => installAnApp(context, ref) : null,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Install an app'),
          ),
          if (lost)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
              child: Text('Connect to the scooter first.', style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
          ProblemSection(enabled: enabled),
          if (!installed) const CompanionUpdateNotice(),
        ],
      ),
    );
  }
}

/// A send the app started by itself, shown in place instead of taking the
/// screen.
/// A send the app made by itself that failed. One under way shows in the
/// update card, with Install now instead and Stop sending.
class _BackgroundSend extends ConsumerWidget {
  const _BackgroundSend();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final op = ref.watch(operationProvider);
    if (op == null || !op.background || op.running) return const SizedBox.shrink();
    final failed = op.steps.where((s) => s.state == StepState.failed).firstOrNull;
    if (failed == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Notice(
        icon: Icons.error_outline_rounded,
        color: Theme.of(context).colorScheme.error,
        title: "Couldn't send the update to the scooter",
        body: '${failed.detail ?? 'The send stopped.'} You can still install it now from here.',
        actions: [TextButton(onPressed: () => ref.read(operationProvider.notifier).clear(), child: const Text('Dismiss'))],
      ),
    );
  }
}

class _StatusCard extends ConsumerWidget {
  const _StatusCard({required this.status, required this.latest, this.canSwitch = true});
  final ScooterStatus status;
  final Release? latest;
  final bool canSwitch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final installed = status.openDashInstalled;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                  color: (installed ? cs.primary : cs.onSurfaceVariant).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
              child: Icon(installed ? Icons.speed_rounded : Icons.dashboard_outlined, color: installed ? cs.primary : cs.onSurfaceVariant),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // Words are never broken: a long version shrinks to fit instead.
                installed
                    ? FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text('OpenDash ${status.openDashVersion ?? ''}',
                            style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                      )
                    : Text("OpenDash isn't installed", style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                Text(installed ? 'Build ${status.openDashBuild}' : 'The stock dashboard is running now',
                    style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          const Divider(),
          const SizedBox(height: 4),
          InfoRow('Home screen', status.openDashIsHome ? 'OpenDash' : 'Stock dashboard'),
          InfoRow('Latest release', latest?.version ?? '—'),
          const _FirmwareBlockRow(),
          if (canSwitch)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey('status-switch-scooter'),
                icon: const Icon(Icons.link_off_rounded, size: 18),
                label: const Text('Switch scooter'),
                onPressed: (ref.watch(operationProvider)?.running ?? false)
                    ? null
                    : () => ref.read(connectionProvider.notifier).disconnect(),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Quiet: read when the scooter connects and after each operation, and
/// hidden where the phone can't read it.
class _FirmwareBlockRow extends ConsumerWidget {
  const _FirmwareBlockRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = firmwareBlockRowText(ref.watch(firmwareBlockStatusProvider).value);
    if (text == null) return const SizedBox.shrink();
    return InfoRow('Ola firmware updates', text, key: const ValueKey('firmware-block-row'));
  }
}

class _OtherApps extends ConsumerWidget {
  const _OtherApps({required this.apps, required this.enabled});
  final List<OtherApp> apps;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    // The ones OpenDash warns about first, then OpenDash's own, the ones it
    // offers, and the ones it knows nothing of; in list order within each.
    final others = apps.where((a) => !a.isOpenDash).toList()..sort((a, b) => a.standing.index.compareTo(b.standing.index));
    final warned = others.where((a) => a.standing == AppStanding.warned).toList();
    if (others.isEmpty) {
      return Card(
        child: ListTile(
          leading: Icon(Icons.check_circle_outline_rounded, color: cs.primary),
          title: const Text('No other apps installed'),
        ),
      );
    }
    // The reason once, in the card: the same paragraph under every app of a
    // mod buried the list (S1 Mods installs four).
    final reasons = {for (final a in warned) '${a.flag!['reason']}'};
    return Column(children: [
      if (warned.isNotEmpty) ...[
        Notice(
          key: const ValueKey('clean-up'),
          icon: Icons.gpp_maybe_rounded,
          color: cs.error,
          title: warned.length == 1 ? 'OpenDash warns about one app here' : 'OpenDash warns about ${warned.length} apps here',
          body: '${reasons.join(' ')}\n\n'
              'Clean up removes ${warned.length == 1 ? 'it' : 'them'}'
              '${apps.any((a) => a.isHelper) ? ' and switches OpenDash Helper back on' : ''}. '
              'You confirm first.',
          actions: [
            FilledButton(
              key: const ValueKey('clean-up-action'),
              style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, minimumSize: const Size(0, 44)),
              onPressed: enabled
                  ? () => cleanUpWarned(context, ref, [for (final a in warned) a.package], helper: apps.any((a) => a.isHelper))
                  : null,
              child: const Text('Clean up'),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (final (i, a) in others.indexed) ...[
            if (i > 0) const Divider(indent: 16),
            _OtherAppTile(app: a, enabled: enabled),
          ],
        ]),
      ),
    ]);
  }
}

class _OtherAppTile extends ConsumerWidget {
  const _OtherAppTile({required this.app, required this.enabled});
  final OtherApp app;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final a = app;
    final known = knownApps[a.package];
    // Named by this phone when it installed it: never for a flagged app.
    final installedName = a.flag == null ? ref.read(prefsProvider).installedLabels[a.package] : null;
    final version = a.versionName == null ? 'Unknown version' : 'Version ${a.versionName}';
    final held = known != null && !known.revoked && known.badVersion(a.versionName);
    // A helper signed by someone else beside an official OpenDash: putting
    // OpenDash back from its release swaps the helper for the one inside it
    // (helperInstallStep). Beside an unofficial OpenDash, removing that
    // OpenDash (the card above) takes both.
    final officialOpenDash = ref.watch(connectionProvider).status?.openDashSigner == SignerCheck.genuine;
    final release = switch (ref.watch(openDashReleaseProvider).value) { ReleaseFound(:final release) => release, _ => null };
    final replaceHelper = a.isHelper && a.signer == SignerCheck.mismatch && officialOpenDash;
    // A notice's Review: this app, scrolled to once and marked, with its
    // Uninstall in view. Uninstall still asks first.
    final focus = ref.watch(reviewFocusProvider);
    final focused = focus != null && a.flag?['id'] == focus.id;
    if (focused && !focus.scrolled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        ref.read(reviewFocusProvider.notifier).scrolled();
        Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 350), alignment: 0.3);
      });
    }
    return ListTile(
      key: ValueKey('other-app-${a.package}'),
      tileColor: focused ? cs.errorContainer.withValues(alpha: 0.45) : null,
      leading: a.flag != null || (known != null && known.revoked)
          ? Icon(Icons.gpp_maybe_rounded, color: cs.error)
          : switch (a.signer) {
              SignerCheck.genuine => Tooltip(
                  message: 'Signed by its developer',
                  child: Icon(Icons.verified_rounded, color: cs.primary),
                ),
              SignerCheck.mismatch => Icon(Icons.gpp_maybe_rounded, color: cs.error),
              _ => null,
            },
      // A package name may break only after a dot, never mid-word.
      title: Text(a.isHelper ? 'OpenDash Helper' : known?.name ?? installedName ?? a.package.replaceAll('.', '.\u200B'), style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text([
            if (a.isHelper) 'Needed by OpenDash',
            if (!a.isHelper && known == null && a.fromOpenDashDeveloper && a.signer == SignerCheck.genuine) "From OpenDash's developer",
            if (known != null && known.tile != known.name) '${known.tile} in OpenDash',
            if (known == null && installedName != null) a.package,
            version,
          ].join(' · ')),
          if (a.flag != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'OpenDash warns about this app',
                key: ValueKey('warned-${a.package}'),
                style: t.textTheme.bodyMedium?.copyWith(color: cs.error, fontWeight: FontWeight.w700),
              ),
            ),
          ],
          if (a.standing == AppStanding.unchecked)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Not checked by OpenDash',
                key: ValueKey('unchecked-${a.package}'),
                // A fact, not a warning: red is kept for the apps OpenDash warns about.
                style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          if (a.isHelper)
            Text('Looks after the scooter while OpenDash updates. It is removed with OpenDash.',
                style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          if (known != null && !known.revoked && !held && (known.hidden || (known.beta && !ref.watch(betaChannelProvider))))
            const Text('Not offered by OpenDash right now'),
          if (known != null && known.revoked)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'OpenDash no longer considers ${known.name} safe to keep. Remove it from the scooter.',
                style: t.textTheme.bodySmall?.copyWith(color: cs.error),
              ),
            ),
          if (held)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'This version has problems. OpenDash on the scooter will offer the way back.',
                style: t.textTheme.bodySmall?.copyWith(color: cs.error),
              ),
            ),
          if (a.signer == SignerCheck.mismatch)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                a.isHelper
                    ? replaceHelper
                        ? "Not signed by OpenDash's developer. Replace puts back the one that comes with OpenDash."
                        : "Not signed by OpenDash's developer. Removing OpenDash here removes it too."
                    : known == null && a.fromOpenDashDeveloper
                    ? "Named like OpenDash's apps but not signed by its developer. "
                        'Remove it unless you put this copy there yourself.'
                    : "Not signed by ${known?.name ?? a.package}'s developer, so it isn't the app OpenDash installs. "
                        'Remove it unless you put this copy there yourself.',
                style: t.textTheme.bodySmall?.copyWith(color: cs.error),
              ),
            ),
        ],
      ),
      // The helper goes with OpenDash, never alone ([uninstallOtherOps]).
      trailing: a.isHelper
          ? replaceHelper
              ? TextButton(
                  key: const ValueKey('replace-helper'),
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  onPressed: enabled && release != null ? () => installNow(context, ref, release) : null,
                  child: const Text('Replace'),
                )
              : null
          : a.flag != null
          ? FilledButton(
              style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, minimumSize: const Size(0, 44)),
              onPressed: enabled ? () => uninstallOther(context, ref, a.package) : null,
              child: const Text('Uninstall'),
            )
          : TextButton(
              style: TextButton.styleFrom(foregroundColor: cs.error),
              onPressed: enabled ? () => uninstallOther(context, ref, a.package) : null,
              child: const Text('Uninstall'),
            ),
    );
  }
}
