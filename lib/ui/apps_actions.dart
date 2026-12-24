import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide StepState;

import '../scooter/app_install.dart' show readAbis;
import '../scooter/apps_sections.dart';
import '../scooter/catalog.dart';
import '../scooter/known_apps.dart';
import '../scooter/operations.dart';
import '../scooter/projection_setup.dart';
import '../state/apps.dart';
import '../state/providers.dart';
import 'actions.dart' show runOperation, cleanUpWarned;
import 'connect_screen.dart';
import 'install_app.dart' show installAnApp;
import 'widgets.dart';

// What the Apps tab's buttons do. Each works whether or not the scooter is
// connected: without it, a sheet says what will happen, the connection
// flow runs, and the job follows once the scooter answers.

/// Said when an app could not be installed or updated from the Apps tab.
const kTryAgainFromApps = 'You can try again from Apps on this phone.';

/// Opens the connection flow above whatever is showing and returns once the
/// scooter is connected or the rider has gone back. Tests set their own.
final appsConnectProvider = Provider<Future<void> Function(BuildContext context)>(
  (ref) => (context) => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'apps-connect'),
      builder: (routeContext) => ConnectScreen(
        onConnected: () {
          final nav = Navigator.of(routeContext);
          final route = ModalRoute.of(routeContext);
          // Anything the connection pushed above (a key screen) goes too.
          nav.popUntil((r) => r == route || r.isFirst);
          if (route != null && route.isCurrent) nav.pop();
        },
      ),
    ),
  ),
);

/// What the sheet before connecting says.
class ConnectAsk {
  const ConnectAsk({required this.title, required this.subtitle, required this.purpose, required this.last});

  /// "Install OpenAuto".
  final String title;

  /// "11 MB · checked and signed by OpenDash".
  final String? subtitle;

  /// "to put it there".
  final String purpose;

  /// The third step: "OpenAuto installs, then you're back here".
  final String last;
}

/// Runs [act] now when the scooter is connected; else asks with [ask],
/// connects, and runs it once the scooter answers.
Future<void> withScooter(BuildContext context, WidgetRef ref, ConnectAsk ask, Future<void> Function(BuildContext context) act) async {
  if (_ready(ref)) return act(context);
  final go = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => ConnectFirstSheet(ask: ask),
  );
  if (go != true || !context.mounted) return;
  final log = ref.read(appLogProvider);
  log.add('apps: connecting first');
  await ref.read(appsConnectProvider)(context);
  if (!context.mounted) return;
  if (!_ready(ref)) {
    log.add('apps: not connected, nothing done');
    return;
  }
  await act(context);
}

bool _ready(WidgetRef ref) {
  final c = ref.read(connectionProvider);
  return c.connected && !c.busy && c.status?.isOlaHeadUnit == true;
}

/// "checked and signed by OpenDash" or "checked by OpenDash".
String checkedLine(CatalogApp app) => app.fromOpenDash ? 'checked and signed by OpenDash' : 'checked by OpenDash';

Future<void> startInstall(BuildContext context, WidgetRef ref, CatalogApp app) {
  final size = sizeText(ref.read(catalogReleasesProvider)[app.id]?.size ?? 0);
  return withScooter(
    context,
    ref,
    ConnectAsk(
      title: 'Install ${app.name}',
      subtitle: [?size, checkedLine(app)].join(' · '),
      purpose: 'to put it there',
      last: "${app.name} installs, then you're back here",
    ),
    (c) => installCatalogApps(c, ref, [app]),
  );
}

Future<void> startUpdates(BuildContext context, WidgetRef ref, List<AppUpdate> updates) {
  final names = [for (final u in updates) u.app.name];
  return withScooter(
    context,
    ref,
    ConnectAsk(
      title: 'Update ${names.join(' and ')}',
      subtitle: updates.length == 1 ? '${updates.single.from} → ${updates.single.release.version} · ${checkedLine(updates.single.app)}' : null,
      purpose: 'to update ${updates.length == 1 ? 'it' : 'them'}',
      last: "${names.length == 1 ? '${names.single} updates' : 'They update'}, then you're back here",
    ),
    (c) => installCatalogApps(c, ref, [for (final u in updates) u.app], update: true),
  );
}

Future<void> startRemove(BuildContext context, WidgetRef ref, OtherApp app) {
  final name = appLabel(app.package);
  return withScooter(
    context,
    ref,
    ConnectAsk(title: 'Remove $name', subtitle: null, purpose: 'to remove it', last: "You confirm, it's removed, then you're back here"),
    (c) => removeScooterApp(c, ref, app),
  );
}

Future<void> startFromFile(BuildContext context, WidgetRef ref) => withScooter(
  context,
  ref,
  const ConnectAsk(
    title: 'Install from a file',
    subtitle: "An APK or bundle on this phone · not checked by OpenDash",
    purpose: 'to put it there',
    last: "You pick the file, it installs, then you're back here",
  ),
  (c) => installAnApp(c, ref),
);

/// The apps OpenDash warns about, all at once, as the scooter screen did.
Future<void> startCleanUp(BuildContext context, WidgetRef ref, List<OtherApp> warned, {required bool helper}) => withScooter(
  context,
  ref,
  ConnectAsk(
    title: warned.length == 1 ? 'Remove this app' : 'Remove these apps',
    subtitle: null,
    purpose: 'to remove ${warned.length == 1 ? 'it' : 'them'}',
    last: "You confirm, they're removed, then you're back here",
  ),
  (c) => cleanUpWarned(c, ref, [for (final a in warned) a.package], helper: helper),
);

/// For an app OpenDash fetches itself from where this phone can't.
Future<void> explainInOpenDash(BuildContext context, CatalogApp app) => showDialog<void>(
  context: context,
  builder: (c) => AlertDialog(
    title: Text('Install ${app.name} on the scooter'),
    content: Text(
      "Open Apps on the scooter's screen and install ${app.tile == app.name ? app.name : '${app.tile} (${app.name})'} there. "
      'OpenDash downloads it and checks it itself.',
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
  ),
);

/// Downloads, checks and installs [apps] from their newest releases, each
/// held to its catalogue package and signer, and removes the copies they
/// replace only when the rider ticks them. The scooter is connected.
Future<void> installCatalogApps(BuildContext context, WidgetRef ref, List<CatalogApp> apps, {bool update = false}) async {
  if (!ref.read(actionsEnabledProvider)) return;
  final log = ref.read(appLogProvider);
  final verb = update ? 'update' : 'install';
  final installable = [for (final a in apps) ?a.installable];
  final releases = ref.read(catalogReleasesProvider.notifier);
  if (installable.any((a) => ref.read(catalogReleasesProvider)[a.id] == null)) {
    await _whileLooking(context, () => releases.lookup([for (final a in installable) if (ref.read(catalogReleasesProvider)[a.id] == null) a], again: true));
    if (!context.mounted) return;
  }
  final found = ref.read(catalogReleasesProvider);
  final offered = <Offered>[
    for (final a in installable)
      if (found[a.id] case final r?) (app: a, release: r),
  ];
  for (final a in apps) {
    if (!offered.any((o) => o.app.id == a.id)) log.add('apps: $verb ${a.id} failed, no release found');
  }
  if (offered.isEmpty) {
    final names = [for (final a in apps) a.name].join(' and ');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Couldn't find $names to download. Check the internet connection, then try again.")));
    return;
  }
  final status = ref.read(connectionProvider).status;
  final installed = {for (final a in status?.otherApps ?? const <OtherApp>[]) a.package};
  final old = replacedCopies(CompanionCatalog.current.apps, installed, forIds: {for (final o in offered) o.app.id});
  var remove = const <OldCopy>[];
  if (old.isNotEmpty) {
    final names = {for (final o in offered) o.app.id: o.app.name};
    final ticked = await showModalBottomSheet<List<OldCopy>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ReplaceSheet(title: '${update ? 'Update' : 'Install'} ${names.values.join(' and ')}', old: old, names: names),
    );
    if (ticked == null || !context.mounted) {
      log.add('apps: $verb ${offered.map((o) => o.app.id).join(', ')} not confirmed');
      return;
    }
    remove = ticked;
  }
  if (!ref.read(actionsEnabledProvider)) return;
  final adb = ref.read(adbProvider);
  List<String>? abis;
  final op = projectionInstallOps(
    adb,
    ref.read(httpProvider),
    offered,
    Directory('${ref.read(downloadDirProvider).path}/apps'),
    inspect: ref.read(inspectProvider),
    remove: remove,
    update: update,
    later: kTryAgainFromApps,
    recheck: (app) async {
      if (app.abiAssets.isNotEmpty) {
        try {
          abis ??= await readAbis(adb);
        } catch (_) {
          abis = const [];
        }
      }
      return releases.recheck(app, abis ?? const []);
    },
    relink: ref.read(connectionProvider.notifier).relink,
  );
  await runOperation(context, ref, op);
  for (final o in offered) {
    log.add(describeAppsOutcome(verb, o.app.id, op));
  }
  final removed = op.steps.where((s) => s.id.startsWith('remove-') && s.state == StepState.done).length;
  if (removed > 0) log.add('apps: removed $removed replaced');
}

/// Removes [app] after the usual question; never OpenDash's own parts.
Future<void> removeScooterApp(BuildContext context, WidgetRef ref, OtherApp app) async {
  if (!removable(app) || !ref.read(actionsEnabledProvider)) return;
  final known = knownApps[app.package];
  final ok = await confirm(
    context,
    title: 'Remove ${known?.name ?? app.package}?',
    body: known == null
        ? 'This removes ${app.package} and its data from the scooter.'
        : 'This removes ${known.name} and its data from the scooter. You can install it again from Apps.',
    confirm: 'Remove',
    danger: true,
  );
  if (!ok || !context.mounted || !ref.read(actionsEnabledProvider)) return;
  final op = uninstallOtherOps(ref.read(adbProvider), app.package);
  await runOperation(context, ref, op);
  final outcome = op.cancelled ? 'stopped' : op.failed ? 'failed' : 'ok';
  ref.read(appLogProvider).add('apps: remove ${removalLabel(app, CompanionCatalog.entries)} $outcome');
}

Future<T> _whileLooking<T>(BuildContext context, Future<T> Function() work) async {
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
          SizedBox(width: 20),
          Expanded(child: Text('Looking for the newest version…')),
        ]),
      ),
    ),
  );
  try {
    return await work();
  } finally {
    nav.pop();
  }
}

/// Before connecting: what is about to happen, in three steps. Pops true
/// for Find my scooter.
class ConnectFirstSheet extends StatelessWidget {
  const ConnectFirstSheet({super.key, required this.ask});
  final ConnectAsk ask;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final muted = t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant);
    Widget step(int n, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.14), shape: BoxShape.circle),
          child: Text('$n', style: t.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w800)),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: t.textTheme.bodyLarge)),
      ]),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(ask.title, key: const ValueKey('connect-first-title'), style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          if (ask.subtitle != null) ...[
            const SizedBox(height: 4),
            Text(ask.subtitle!, style: muted),
          ],
          const SizedBox(height: 14),
          Text('Connect to your scooter ${ask.purpose}. Keep the scooter parked with the screen on.', style: t.textTheme.bodyLarge),
          const SizedBox(height: 10),
          step(1, "Phone on the scooter's hotspot or the same Wi-Fi"),
          step(2, 'Find the scooter and connect'),
          step(3, ask.last),
          const SizedBox(height: 18),
          FilledButton.icon(
            key: const ValueKey('apps-find-scooter'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.cable_rounded),
            label: const Text('Find my scooter'),
          ),
          const SizedBox(height: 4),
          TextButton(
            key: const ValueKey('apps-not-now'),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
        ]),
      ),
    );
  }
}

/// The older apps an install replaces, each unticked until the rider ticks
/// it. Pops the ticked ones, or null for Cancel.
class ReplaceSheet extends StatefulWidget {
  const ReplaceSheet({super.key, required this.title, required this.old, required this.names});
  final String title;
  final List<OldCopy> old;

  /// The new apps' names, by catalogue id.
  final Map<String, String> names;

  @override
  State<ReplaceSheet> createState() => _ReplaceSheetState();
}

class _ReplaceSheetState extends State<ReplaceSheet> {
  final _ticked = <String>{};

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.title, style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text("Remove the older app too? Keep it until you've tried the new one: it's removed only once the new one is in.", style: muted),
          const SizedBox(height: 8),
          for (final o in widget.old)
            CheckboxListTile(
              key: ValueKey('apps-remove-${o.package}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text('Remove ${o.name}'),
              subtitle: Text('${widget.names[o.forApp] ?? 'The new app'} replaces it on the scooter.'),
              value: _ticked.contains(o.package),
              onChanged: (v) => setState(() => v == true ? _ticked.add(o.package) : _ticked.remove(o.package)),
            ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                key: const ValueKey('apps-replace-go'),
                onPressed: () => Navigator.pop(context, [for (final o in widget.old) if (_ticked.contains(o.package)) o]),
                child: const Text('Continue'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
