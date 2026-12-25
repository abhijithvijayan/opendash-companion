import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/apps_sections.dart';
import '../scooter/catalog.dart';
import '../scooter/ids.dart';
import '../scooter/known_apps.dart';
import '../scooter/operations.dart';
import '../state/apps.dart';
import '../state/notices.dart';
import '../state/providers.dart';
import 'actions.dart' show installNow;
import 'apps_actions.dart';
import 'report_actions.dart' show openUrl;
import 'tab_header.dart';
import 'unofficial_card.dart';
import 'widgets.dart';
import '../releases/release.dart';

/// Rows shown under "On your scooter" before See all.
const kAppsShown = 4;

/// The Apps tab: the catalogue to browse at any time, and with the scooter
/// connected its updates, the apps that need the rider and the rest of what
/// is installed. Installing, updating or removing connects first when needed.
class AppsScreen extends ConsumerStatefulWidget {
  const AppsScreen({super.key, this.bottomNavigationBar, this.onOpenScooter});
  final Widget? bottomNavigationBar;

  /// Opens the Scooter tab, where the connection is managed.
  final VoidCallback? onOpenScooter;

  @override
  ConsumerState<AppsScreen> createState() => _AppsScreenState();
}

class _AppsScreenState extends ConsumerState<AppsScreen> {
  bool _all = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _lookUp());
  }

  void _lookUp({bool again = false}) {
    if (!mounted) return;
    unawaited(ref.read(catalogReleasesProvider.notifier).lookup(appsToLookUp(ref.read(appsSectionsProvider)), again: again));
  }

  @override
  Widget build(BuildContext context) {
    // New apps to look up once the scooter says what it has.
    ref.listen(appsSectionsProvider, (prev, next) {
      if (prev?.connected != next.connected || prev?.installed != next.installed || prev?.checking != next.checking) _lookUp();
    });
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final s = ref.watch(appsSectionsProvider);
    final conn = ref.watch(connectionProvider);
    final check = ref.watch(appCheckProvider);
    final busy = conn.busy || (ref.watch(operationProvider)?.running ?? false);
    final muted = t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.4);
    final warned = [for (final n in s.needsYou) if (n.kind == NeedsKind.flagged) n.app];
    final helper = s.onScooter.any((a) => a.isHelper) || s.needsYou.any((n) => n.app.isHelper);
    final shown = _all || s.onScooter.length <= kAppsShown + 1 ? s.onScooter : s.onScooter.take(kAppsShown).toList();
    final toGet = s.fromOpenDash.length + s.more.length;

    return Scaffold(
      bottomNavigationBar: widget.bottomNavigationBar,
      appBar: TabHeader(
        title: 'Apps',
        chip: ConnectionChip(
          onConnect: busy ? null : () => ref.read(appsConnectProvider)(context),
          onOpenScooter: widget.onOpenScooter,
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: busy ? null : _refresh,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          key: const ValueKey('apps-list'),
          // Built whole, so a notice's Review can scroll to an app far down.
          scrollCacheExtent: const ScrollCacheExtent.pixels(10000),
          padding: EdgeInsets.fromLTRB(20, 8, 20, widget.bottomNavigationBar == null ? 32 : 112),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('apps-from-file'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: busy ? null : () => startFromFile(context, ref),
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('From a file'),
              ),
            ),
            const SizedBox(height: 12),
            if (!s.connected)
              Text(
                "Browse now. You'll connect to the scooter when you install, update or remove something.",
                key: const ValueKey('apps-browse-note'),
                style: muted,
              )
            else if (!conn.connected)
              Text("Not connected right now. You'll connect again when you install, update or remove something.", style: muted),
            if (s.connected) ...[
              if (s.updates.isNotEmpty) ...[
                SectionLabel(
                  'Updates · ${s.updates.length}',
                  trailing: s.updates.length > 1
                      ? FilledButton(
                          key: const ValueKey('apps-update-all'),
                          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                          onPressed: busy ? null : () => startUpdates(context, ref, s.updates),
                          child: const Text('Update all'),
                        )
                      : null,
                ),
                _Group(children: [
                  for (final u in s.updates)
                    _Row(
                      key: ValueKey('apps-update-${u.app.id}'),
                      icon: _AppIcon(app: u.app),
                      title: u.app.name,
                      subtitle: Text([
                        '${u.from} → ${u.release.version}',
                        ?u.whatsNew,
                      ].join(' · ')),
                      trailing: OutlinedButton(
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                        onPressed: busy ? null : () => startUpdates(context, ref, [u]),
                        child: const Text('Update'),
                      ),
                      onTap: () => openAppPage(context, package: u.app.package),
                    ),
                ]),
              ],
              if (s.needsYou.isNotEmpty) ...[
                const SectionLabel('Needs you'),
                if (warned.isNotEmpty) ...[
                  _CleanUp(warned: warned, helper: helper, busy: busy || s.checking),
                  const SizedBox(height: 12),
                ],
                _Group(children: [for (final n in s.needsYou) _NeedsRow(item: n, busy: busy)]),
              ],
              SectionLabel('On your scooter · ${s.onScooter.length}'),
              if (check != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Text('Checking who signed them, ${check.done} of ${check.total}', key: const ValueKey('apps-checking'), style: muted),
                ),
              if (s.onScooter.isEmpty)
                Card(
                  child: ListTile(
                    leading: Icon(Icons.check_circle_outline_rounded, color: cs.primary),
                    title: Text(s.needsYou.isEmpty ? 'No other apps installed' : 'Nothing else installed'),
                  ),
                )
              else
                _Group(children: [
                  for (final a in shown) _InstalledRow(app: a, busy: busy),
                  if (shown.length < s.onScooter.length)
                    _SeeAll(
                      text: 'See all ${s.onScooter.length}${toGet > 0 ? ' · and $toGet more to get' : ''}',
                      onTap: () => setState(() => _all = true),
                    ),
                ]),
            ],
            if (!s.offers) ...[
              const SizedBox(height: 16),
              const UnofficialCompanionCard(),
            ] else ...[
              if (s.fromOpenDash.isNotEmpty) ...[
                const SectionLabel('From OpenDash'),
                _Group(children: [for (final a in s.fromOpenDash) _CatalogRow(app: a, busy: busy)]),
              ],
              if (s.more.isNotEmpty) ...[
                SectionLabel(
                  'More apps',
                  trailing: Text('Checked by OpenDash', style: t.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                ),
                _Group(children: [for (final a in s.more) _CatalogRow(app: a, busy: busy)]),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    _lookUp(again: true);
    if (ref.read(connectionProvider).connected) await ref.read(connectionProvider.notifier).refresh();
  }
}

/// Opens an app's page: [package] is looked up again on every build, so
/// the page follows an install or removal.
Future<void> openAppPage(BuildContext context, {required String package}) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(settings: const RouteSettings(name: 'app-page'), builder: (_) => AppPage(package: package)),
);

/// White cards of rows split by thin lines, as in the scooter screen.
class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(children: [
      for (final (i, c) in children.indexed) ...[
        if (i > 0) const Divider(height: 1, indent: 16),
        c,
      ],
    ]),
  );
}

/// One app: its icon, name, a line under it, and a button.
class _Row extends StatelessWidget {
  const _Row({super.key, required this.icon, required this.title, this.subtitle, this.trailing, this.onTap, this.tint});
  final Widget icon;
  final String title;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Material(
      color: tint ?? Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(children: [
              icon,
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                  if (subtitle != null)
                    DefaultTextStyle.merge(
                      style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant, height: 1.35),
                      child: subtitle!,
                    ),
                ]),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ]),
          ),
        ),
      ),
    );
  }
}

class _SeeAll extends StatelessWidget {
  const _SeeAll({required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return InkWell(
      key: const ValueKey('apps-see-all'),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            Expanded(child: Text(text, style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.primary, fontWeight: FontWeight.w600))),
            Icon(Icons.chevron_right_rounded, color: t.colorScheme.primary),
          ]),
        ),
      ),
    );
  }
}

/// A plain sign for what an app does; never a picture taken from it.
IconData appIconData(String icon, String id) => switch (icon) {
  'android-auto' => Icons.directions_car_rounded,
  'carplay' => Icons.phone_iphone_rounded,
  'browser' => Icons.public_rounded,
  'map' => Icons.map_rounded,
  _ => switch (id) {
    'maps' => Icons.map_rounded,
    'newpipe' => Icons.smart_display_rounded,
    'square' => Icons.music_note_rounded,
    'weather' => Icons.wb_sunny_rounded,
    'localsend' => Icons.send_to_mobile_rounded,
    'file-manager' => Icons.folder_rounded,
    'terminal' => Icons.terminal_rounded,
    _ => Icons.apps_rounded,
  },
};

class _AppIcon extends StatelessWidget {
  const _AppIcon({this.app, this.icon, this.color, this.size = 40});
  final CatalogApp? app;
  final IconData? icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? (app?.fromOpenDash == true ? cs.primary : cs.secondary);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(size / 4)),
      child: Icon(icon ?? (app == null ? Icons.android_rounded : appIconData(app!.icon, app!.id)), color: c, size: size * 0.55),
    );
  }
}

CatalogApp? _catalogFor(String pkg) => switch (CompanionCatalog.entries[pkg]) {
  final e? => CatalogApp(e),
  null => null,
};

String _nameOf(OtherApp a, WidgetRef ref) {
  if (a.isHelper) return 'OpenDash Helper';
  if (a.package == kLinkEnginePackage) return 'OpenDash Link';
  final known = knownApps[a.package];
  if (known != null) return known.name;
  return _labelOf(a, ref) ?? a.package.replaceAll('.', '.\u200B');
}

/// The name this phone kept when it installed [a]: never for a flagged app,
/// nor one the catalogue names.
String? _labelOf(OtherApp a, WidgetRef ref) =>
    a.flag != null || knownApps.containsKey(a.package) ? null : ref.read(prefsProvider).installedLabels[a.package];

class _CatalogRow extends ConsumerWidget {
  const _CatalogRow({required this.app, required this.busy});
  final CatalogApp app;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = sizeText(ref.watch(catalogReleasesProvider)[app.id]?.size ?? 0);
    return _Row(
      key: ValueKey('apps-get-${app.id}'),
      icon: _AppIcon(app: app),
      title: app.name,
      subtitle: Text([
        if (app.description.isNotEmpty) app.fromOpenDash || app.tile == app.name ? app.description : app.tile else app.tile,
        ?size,
      ].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: _GetButton(app: app, busy: busy),
      onTap: () => openAppPage(context, package: app.package),
    );
  }
}

class _GetButton extends ConsumerWidget {
  const _GetButton({required this.app, required this.busy, this.wide = false});
  final CatalogApp app;
  final bool busy;
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = wide
        ? FilledButton.styleFrom(minimumSize: const Size.fromHeight(48))
        : FilledButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 16));
    final outlined = wide
        ? OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48))
        : OutlinedButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 14));
    return switch (app.action) {
      AppAction.install => FilledButton(
        key: ValueKey('apps-install-${app.id}'),
        style: style,
        onPressed: busy ? null : () => startInstall(context, ref, app),
        child: const Text('Install'),
      ),
      AppAction.howTo => OutlinedButton(
        key: ValueKey('apps-howto-${app.id}'),
        style: outlined,
        onPressed: () {
          ref.read(appLogProvider).add('apps: how to install ${app.id}');
          openUrl(context, ref, app.howTo!);
        },
        child: const Text('How to install'),
      ),
      AppAction.inOpenDash => OutlinedButton(
        key: ValueKey('apps-in-opendash-${app.id}'),
        style: outlined,
        onPressed: () => explainInOpenDash(context, app),
        child: const Text('Install on the scooter'),
      ),
    };
  }
}

/// Where a notice's Review asked to look: scrolled to once and marked.
bool _focused(BuildContext context, WidgetRef ref, OtherApp a) {
  final focus = ref.watch(reviewFocusProvider);
  final focused = focus != null && a.flag?['id'] == focus.id;
  if (focused && !focus.scrolled) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      ref.read(reviewFocusProvider.notifier).scrolled();
      Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 350), alignment: 0.3);
    });
  }
  return focused;
}

class _NeedsRow extends ConsumerWidget {
  const _NeedsRow({required this.item, required this.busy});
  final NeedsYou item;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final a = item.app;
    final focused = _focused(context, ref, a);
    final replaced = item.kind == NeedsKind.replaced;
    final amber = t.brightness == Brightness.dark ? const Color(0xFFFFB95C) : const Color(0xFF8A5300);
    final known = knownApps[a.package];
    // A helper signed by someone else beside an official OpenDash: putting
    // OpenDash back from its release swaps it for the one inside.
    final officialOpenDash = ref.watch(connectionProvider).status?.openDashSigner == SignerCheck.genuine;
    final release = switch (ref.watch(openDashReleaseProvider).value) { ReleaseFound(:final release) => release, _ => null };
    final replaceHelper = a.isHelper && a.signer == SignerCheck.mismatch && officialOpenDash;
    final why = switch (item.kind) {
      NeedsKind.flagged => _firstSentence('${a.flag!['reason']}'),
      NeedsKind.untrusted => a.isHelper
          ? "not signed by OpenDash's developer"
          : known == null && a.fromOpenDashDeveloper
          ? "named like OpenDash's apps, not signed by its developer"
          : 'not signed by its developer',
      NeedsKind.revoked => 'pulled by OpenDash',
      NeedsKind.replaced => null,
    };
    final Widget? action = replaceHelper
        ? OutlinedButton(
            key: const ValueKey('replace-helper'),
            style: OutlinedButton.styleFrom(foregroundColor: cs.error, minimumSize: const Size(0, 44)),
            onPressed: !busy && release != null && ref.read(actionsEnabledProvider) ? () => installNow(context, ref, release) : null,
            child: const Text('Replace'),
          )
        : !removable(a)
        ? null
        : item.kind == NeedsKind.flagged
        ? FilledButton(
            style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, minimumSize: const Size(0, 44)),
            onPressed: busy ? null : () => startRemove(context, ref, a),
            child: const Text('Remove'),
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: replaced ? cs.primary : cs.error, minimumSize: const Size(0, 44)),
            onPressed: busy ? null : () => startRemove(context, ref, a),
            child: const Text('Remove'),
          );
    return _Row(
      key: ValueKey('other-app-${a.package}'),
      tint: focused ? cs.errorContainer.withValues(alpha: 0.45) : null,
      icon: _AppIcon(
        icon: replaced ? Icons.autorenew_rounded : Icons.gpp_maybe_rounded,
        color: replaced ? amber : cs.error,
      ),
      title: _nameOf(a, ref),
      subtitle: Text.rich(
        TextSpan(children: [
          if (replaced) ...[
            TextSpan(text: 'Replaced', style: TextStyle(color: amber, fontWeight: FontWeight.w700)),
            TextSpan(text: ' by ${item.by}'),
          ] else ...[
            TextSpan(
              text: switch (item.kind) {
                NeedsKind.revoked => 'No longer safe',
                _ => 'Not trusted',
              },
              style: TextStyle(color: cs.error, fontWeight: FontWeight.w700),
            ),
            if (why != null) TextSpan(text: ' · $why'),
          ],
        ]),
        key: item.kind == NeedsKind.flagged ? ValueKey('warned-${a.package}') : null,
      ),
      trailing: action,
      onTap: () => openAppPage(context, package: a.package),
    );
  }
}

String _firstSentence(String s) {
  final m = RegExp(r'^.*?[.!?](\s|$)').firstMatch(s.trim());
  final first = (m?.group(0) ?? s).trim().replaceFirst(RegExp(r'[.!?]$'), '');
  return first.isEmpty ? first : first[0].toLowerCase() + first.substring(1);
}

class _CleanUp extends ConsumerWidget {
  const _CleanUp({required this.warned, required this.helper, required this.busy});
  final List<OtherApp> warned;
  final bool helper;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    // The reason once, in the card: the same paragraph under every app of a
    // mod buried the list (S1 Mods installs four).
    final reasons = {for (final a in warned) '${a.flag!['reason']}'};
    return Notice(
      key: const ValueKey('clean-up'),
      icon: Icons.gpp_maybe_rounded,
      color: cs.error,
      title: warned.length == 1 ? 'OpenDash warns about one app here' : 'OpenDash warns about ${warned.length} apps here',
      body: '${reasons.join(' ')}\n\n'
          'Clean up removes ${warned.length == 1 ? 'it' : 'them'}'
          '${helper ? ' and switches OpenDash Helper back on' : ''}. '
          'You confirm first.',
      actions: [
        FilledButton(
          key: const ValueKey('clean-up-action'),
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, minimumSize: const Size(0, 44)),
          onPressed: busy ? null : () => startCleanUp(context, ref, warned, helper: helper),
          child: const Text('Clean up'),
        ),
      ],
    );
  }
}

/// Of an app whose signer is still to be read.
const kNotCheckedYet = 'Not checked yet';

/// The short line under an installed app: who made it, its version, and
/// what OpenDash says of it.
List<String> _installedFacts(OtherApp a, CatalogApp? app, AppUpdate? update, {String? label}) => [
  if (a.isHelper) 'Needed by OpenDash',
  if (a.package == kLinkEnginePackage) 'Part of OpenDash',
  if (!a.isHelper && a.package != kLinkEnginePackage && app == null && a.fromOpenDashDeveloper && a.signer == SignerCheck.genuine)
    "From OpenDash's developer",
  if (app != null && app.tile != app.name) '${app.tile} in OpenDash',
  // Named by this phone: the package says which app it is.
  if (app == null && label != null) a.package,
  a.versionName ?? 'Unknown version',
  if (update != null)
    'update to ${update.release.version}'
  else if (!a.checking && app?.installable != null && a.versionName != null)
    'up to date',
];

class _InstalledRow extends ConsumerWidget {
  const _InstalledRow({required this.app, required this.busy});
  final OtherApp app;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final a = app;
    final entry = _catalogFor(a.package);
    final update = ref.watch(appsSectionsProvider).updates.where((u) => u.app.package == a.package).firstOrNull;
    final known = knownApps[a.package];
    final held = known != null && !known.revoked && known.badVersion(a.versionName);
    final ours = (a.isHelper && !a.checking) || a.package == kLinkEnginePackage || (a.fromOpenDashDeveloper && a.signer == SignerCheck.genuine);
    final focused = _focused(context, ref, a);
    return _Row(
      key: ValueKey('other-app-${a.package}'),
      tint: focused ? cs.errorContainer.withValues(alpha: 0.45) : null,
      icon: _AppIcon(app: entry, color: ours ? cs.primary : null),
      title: _nameOf(a, ref),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_installedFacts(a, entry, update, label: _labelOf(a, ref)).join(' · ')),
        if (a.checking)
          Text(
            kNotCheckedYet,
            key: ValueKey('checking-${a.package}'),
            style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          )
        else if (a.standing == AppStanding.unchecked)
          Text(
            'Not checked by OpenDash',
            key: ValueKey('unchecked-${a.package}'),
            // A fact, not a warning: red is kept for the apps OpenDash warns about.
            style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        if (held)
          Text('This version has problems. OpenDash on the scooter will offer the way back.',
              style: t.textTheme.bodySmall?.copyWith(color: cs.error)),
        if (known != null && !known.revoked && !held && (known.hidden || (known.beta && !ref.watch(betaChannelProvider))))
          Text('Not offered by OpenDash right now', style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      ]),
      trailing: PopupMenuButton<String>(
        key: ValueKey('apps-menu-${a.package}'),
        tooltip: 'More for ${_nameOf(a, ref)}',
        icon: const Icon(Icons.more_vert_rounded),
        onSelected: (v) => switch (v) {
          'remove' => startRemove(context, ref, a),
          _ => openAppPage(context, package: a.package),
        },
        itemBuilder: (_) => [
          if (removable(a)) PopupMenuItem(value: 'remove', enabled: !busy, child: const Text('Remove')),
          const PopupMenuItem(value: 'info', child: Text('App info')),
        ],
      ),
      onTap: () => openAppPage(context, package: a.package),
    );
  }
}

/// One app's page: what it is, what the scooter has, and what can be done.
class AppPage extends ConsumerWidget {
  const AppPage({super.key, required this.package});
  final String package;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final s = ref.watch(appsSectionsProvider);
    final conn = ref.watch(connectionProvider);
    final busy = conn.busy || (ref.watch(operationProvider)?.running ?? false);
    final app = _catalogFor(package);
    final installed = [
      ...s.onScooter,
      for (final n in s.needsYou) n.app,
    ].where((a) => a.package == package).firstOrNull;
    final needs = s.needsYou.where((n) => n.app.package == package).firstOrNull;
    final update = s.updates.where((u) => u.app.package == package).firstOrNull;
    final release = app == null ? null : ref.watch(catalogReleasesProvider)[app.id];
    final known = knownApps[package];
    final name = installed != null ? _nameOf(installed, ref) : app?.name ?? package;
    final muted = t.textTheme.bodyLarge?.copyWith(color: cs.onSurfaceVariant, height: 1.4);
    final offered = s.offers && app != null && [...s.fromOpenDash, ...s.more].any((m) => m.id == app.id);
    // An app on the scooter that this one replaces.
    final replaces = app == null || !s.connected
        ? const <String>[]
        : [
            for (final n in s.needsYou)
              if (n.kind == NeedsKind.replaced && CompanionCatalog.entries[n.app.package]?['replacedBy'] == app.id) _nameOf(n.app, ref),
          ];
    final replacedBy = needs?.kind == NeedsKind.replaced ? needs!.by : null;
    final signer = installed?.signer;
    final checked = installed != null && (installed.flag != null || signer == SignerCheck.mismatch)
        ? null
        : installed != null && installed.checking
        ? kNotCheckedYet
        : app == null
        ? (installed != null && installed.fromOpenDashDeveloper && signer == SignerCheck.genuine ? "Signed by OpenDash's developer" : null)
        : app.fromOpenDash
        ? 'Signed by OpenDash'
        : 'Checked by OpenDash';
    final size = sizeText(update?.release.size ?? release?.size ?? 0);
    final whatsNew = whatsNewLine(update?.release.notes ?? release?.notes ?? '');

    return Scaffold(
      appBar: AppBar(title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: ListView(
        key: const ValueKey('app-page'),
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Row(children: [
            _AppIcon(
              app: app,
              size: 64,
              icon: needs != null && needs.notTrusted ? Icons.gpp_maybe_rounded : null,
              color: needs != null && needs.notTrusted ? cs.error : null,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.3)),
                Text(
                  [
                    if (app != null && app.tile != app.name) app.tile,
                    if (app != null && app.fromOpenDash) 'by the developer behind OpenDash',
                    if (app == null && installed != null && !installed.isHelper) package.replaceAll('.', '.\u200B'),
                  ].join(' · '),
                  key: const ValueKey('app-page-by'),
                  style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
          if (app != null && app.description.isNotEmpty) Text(app.description, style: muted),
          if (installed?.isHelper == true)
            Text('Looks after the scooter while OpenDash updates. It is removed with OpenDash.', style: muted),
          if (needs != null && needs.notTrusted) ...[
            const SizedBox(height: 12),
            Notice(
              icon: Icons.gpp_maybe_rounded,
              color: cs.error,
              title: needs.kind == NeedsKind.flagged
                  ? 'OpenDash warns about this app'
                  : needs.kind == NeedsKind.revoked
                  ? 'OpenDash no longer considers $name safe to keep'
                  : 'Not trusted',
              body: switch (needs.kind) {
                NeedsKind.flagged => '${installed!.flag!['reason']}',
                NeedsKind.revoked => 'It was pulled from the apps OpenDash offers. Remove it from the scooter.',
                _ => installed!.isHelper
                    ? "Not signed by OpenDash's developer. Installing OpenDash again from its release puts back the one that comes with it."
                    : known == null && installed.fromOpenDashDeveloper
                    ? "Named like OpenDash's apps but not signed by its developer. Remove it unless you put this copy there yourself."
                    : "Not signed by ${known?.name ?? package}'s developer, so it isn't the app OpenDash installs. "
                          'Remove it unless you put this copy there yourself.',
              },
            ),
          ],
          if (replacedBy != null) ...[
            const SizedBox(height: 12),
            Notice(
              icon: Icons.autorenew_rounded,
              color: cs.tertiary,
              title: 'Replaced by $replacedBy',
              body: 'Get $replacedBy from Apps, try it, then remove this one.',
            ),
          ],
          if (replaces.isNotEmpty) ...[
            const SizedBox(height: 12),
            Notice(
              key: const ValueKey('app-page-replaces'),
              icon: Icons.autorenew_rounded,
              title: 'Replaces ${replaces.join(' and ')} on your scooter',
              body: "Keep both until you've tried it.",
            ),
          ],
          const SizedBox(height: 20),
          if (update != null)
            FilledButton(
              key: const ValueKey('app-page-update'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: busy ? null : () => startUpdates(context, ref, [update]),
              child: Text('Update to ${update.release.version}'),
            )
          else if (installed == null && offered) ...[
            _GetButton(app: app, busy: busy, wide: true),
            if (app.action == AppAction.inOpenDash) ...[
              const SizedBox(height: 8),
              Text(
                "This phone can't download it. Install it from Apps on the scooter's screen: OpenDash downloads it and checks it itself.",
                key: const ValueKey('app-page-in-opendash'),
                style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ],
          if (installed != null && removable(installed)) ...[
            const SizedBox(height: 10),
            OutlinedButton(
              key: const ValueKey('app-page-remove'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                foregroundColor: cs.error,
                side: BorderSide(color: cs.error.withValues(alpha: 0.5)),
              ),
              onPressed: busy ? null : () => startRemove(context, ref, installed),
              child: const Text('Remove'),
            ),
          ],
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Column(children: [
                if (installed != null) InfoRow('On your scooter', installed.versionName ?? 'Unknown version'),
                if (whatsNew != null) InfoRow("What's new", whatsNew),
                if (size != null && (installed == null || update != null)) InfoRow('Download', size),
                if (app != null && app.license.isNotEmpty) InfoRow('Licence', app.license),
                InfoRow(
                  'Checked',
                  checked ?? (installed != null && (installed.flag != null || signer == SignerCheck.mismatch) ? 'Not trusted' : 'Not checked by OpenDash'),
                  key: const ValueKey('app-page-checked'),
                  valueColor: checked == null && installed != null && (installed.flag != null || signer == SignerCheck.mismatch) ? cs.error : null,
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
