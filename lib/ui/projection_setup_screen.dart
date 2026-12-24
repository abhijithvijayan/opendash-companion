import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/projection_setup.dart';
import '../state/projection.dart';
import '../state/providers.dart';
import 'actions.dart' show runOperation;

/// After OpenDash is installed: one question, which phone the rider brings,
/// and OpenDash's own projection app for it installed from the catalogue.
class ProjectionSetupScreen extends ConsumerStatefulWidget {
  const ProjectionSetupScreen({super.key, required this.offer});
  final ProjectionOffer offer;

  @override
  ConsumerState<ProjectionSetupScreen> createState() => _ProjectionSetupScreenState();
}

class _ProjectionSetupScreenState extends ConsumerState<ProjectionSetupScreen> {
  late ProjectionChoice _choice = widget.offer.preselected;

  /// The old copies the rider ticked for removal, by package.
  final _remove = <String>{};

  @override
  void initState() {
    super.initState();
    ref.read(appLogProvider).add('projection setup: shown (${[for (final a in widget.offer.apps) a.app.id].join(', ')})');
  }

  Future<void> _go() async {
    final prefs = ref.read(prefsProvider);
    final log = ref.read(appLogProvider);
    final choice = _choice;
    if (choice == ProjectionChoice.notNow) {
      await prefs.setProjectionAsked();
      log.add(describeProjectionOutcome(choice, null));
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (!ref.read(actionsEnabledProvider)) return;
    final op = projectionInstallOps(
      ref.read(adbProvider),
      ref.read(httpProvider),
      widget.offer.chosen(choice),
      Directory('${ref.read(downloadDirProvider).path}/projection'),
      inspect: ref.read(inspectProvider),
      remove: [for (final o in widget.offer.replacedBy(choice)) if (_remove.contains(o.package)) o],
      recheck: ref.read(projectionReleasesProvider.notifier).recheck,
      relink: ref.read(connectionProvider.notifier).relink,
    );
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    final done = runOperation(context, ref, op);
    // The progress screen is on top: this one goes, so Done there returns
    // to where setup began.
    if (route != null) nav.removeRoute(route);
    await done;
    log.add(describeProjectionOutcome(choice, op));
    // A failure is not an answer: the step comes back after the next install.
    if (!op.failed && !op.cancelled) await prefs.setProjectionAsked();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final offer = widget.offer;
    final old = offer.replacedBy(_choice);
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(
                  "Your phone on the scooter's screen",
                  key: const ValueKey('projection-title'),
                  style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Text('Which phone do you ride with?', style: t.textTheme.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 16),
                for (final c in offer.choices) ...[
                  _Option(
                    key: ValueKey('projection-${c.name}'),
                    title: _title(c),
                    app: _app(c),
                    line: _line(c),
                    selected: c == _choice,
                    onTap: () => setState(() => _choice = c),
                  ),
                  const SizedBox(height: 8),
                ],
                for (final o in old)
                  _Remove(
                    key: ValueKey('projection-remove-${o.package}'),
                    name: o.name,
                    by: offer.apps.firstWhere((a) => a.app.id == o.forApp).app.name,
                    value: _remove.contains(o.package),
                    onChanged: (v) => setState(() => v ? _remove.add(o.package) : _remove.remove(o.package)),
                  ),
                const Spacer(),
                const SizedBox(height: 12),
                Text(
                  kAddLater,
                  key: const ValueKey('projection-later'),
                  textAlign: TextAlign.center,
                  style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey('projection-go'),
                  onPressed: _go,
                  child: Text(_choice == ProjectionChoice.notNow ? 'Continue' : 'Install'),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  String _title(ProjectionChoice c) => switch (c) {
    ProjectionChoice.android => 'Android phone',
    ProjectionChoice.iphone => 'iPhone',
    ProjectionChoice.both => 'Both',
    ProjectionChoice.notNow => 'Not now',
  };

  String? _app(ProjectionChoice c) => switch (c) {
    ProjectionChoice.android => widget.offer.android?.app.name,
    ProjectionChoice.iphone => widget.offer.iphone?.app.name,
    _ => null,
  };

  String? _line(ProjectionChoice c) => switch (c) {
    ProjectionChoice.android => 'Maps, music and calls from an Android phone.',
    ProjectionChoice.iphone => 'Maps, music and calls from an iPhone.',
    ProjectionChoice.both => [for (final a in widget.offer.apps) a.app.name].join(' and '),
    ProjectionChoice.notNow => null,
  };
}

/// One choice: a card with a radio mark, tinted when picked.
class _Option extends StatelessWidget {
  const _Option({super.key, required this.title, this.app, this.line, required this.selected, required this.onTap});
  final String title;
  final String? app;
  final String? line;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: selected ? cs.primary : cs.outlineVariant, width: selected ? 1.5 : 1),
    );
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      child: Material(
        color: selected ? cs.primary.withValues(alpha: 0.10) : cs.surfaceContainer,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(children: [
              Icon(
                selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                color: selected ? cs.primary : cs.outline,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text.rich(TextSpan(children: [
                    TextSpan(text: title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (app != null) TextSpan(text: '  $app', style: TextStyle(color: cs.onSurfaceVariant)),
                  ]), style: t.textTheme.titleMedium),
                  if (line != null) ...[
                    const SizedBox(height: 2),
                    Text(line!, style: t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "Remove" and the old app's name, unticked until the rider ticks it. Not a ListTile:
/// its height has to be known for the screen to fit without scrolling.
class _Remove extends StatelessWidget {
  const _Remove({super.key, required this.name, required this.by, required this.value, required this.onChanged});
  final String name, by;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Checkbox(value: value, onChanged: (v) => onChanged(v ?? false)),
            const SizedBox(width: 4),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Remove $name', style: t.textTheme.bodyLarge),
                Text('$by replaces it on the scooter.', style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
