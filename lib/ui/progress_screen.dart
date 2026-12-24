import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide StepState;

import '../releases/release.dart' show byHandLabel;
import '../scooter/operations.dart';
import '../state/projection.dart';
import '../state/providers.dart';
import 'community_nudge.dart';
import 'projection_setup_screen.dart';
import 'actions.dart' show replaceAfterFailure;
import 'report_actions.dart' show openUrl;
import 'scooter_preview_screen.dart';
import 'update_alerts.dart';
import 'update_notices.dart';

class ProgressScreen extends ConsumerWidget {
  const ProgressScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final op = ref.watch(operationProvider);
    // OpenDash is on the scooter: the moment to ask, once, for update
    // alerts; the card below asks again after each install until they're on.
    ref.listen(operationProvider, (prev, next) {
      if ((prev?.running ?? false) && next != null && _installed(next)) {
        askForUpdateAlertsOnce(ref);
      }
    });
    final t = Theme.of(context);
    if (op == null) return const Scaffold();
    final running = op.running;
    final warned = op.steps.any((s) => s.state == StepState.warning);
    final canPreviewTrial =
        op.viewLivePreview &&
        !running &&
        !op.failed &&
        !op.cancelled &&
        op.steps.every((s) => s.state == StepState.done);
    return PopScope(
      canPop: !running,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop &&
            await _confirmStop(context, op.title) &&
            context.mounted) {
          await ref.read(operationProvider.notifier).cancel();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(op.title),
          automaticallyImplyLeading: !running,
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  key: const ValueKey('progress-list'),
                  // This fixed progress summary is short; keep its rows built
                  // so actions below the first screen can be reached reliably.
                  scrollCacheExtent: const ScrollCacheExtent.pixels(10000),
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  children: [
                    _Headline(
                      running: running,
                      failed: op.failed,
                      warned: warned,
                      cancelled: op.cancelled,
                      onScooter: op.onScooter,
                    ),
                    // The one thing left to do is on the scooter, and it
                    // can't wait: said first, above the steps.
                    if (canPreviewTrial) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: t.colorScheme.primary.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: t.colorScheme.primary.withValues(alpha: 0.35)),
                        ),
                        child: Column(
                          children: [
                            Text(
                              'Tap Keep on the scooter',
                              key: const ValueKey('tap-keep'),
                              style: t.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'You have 30 seconds. If you don\'t tap Keep, the scooter goes back to the theme it had.',
                              style: t.textTheme.bodyMedium?.copyWith(
                                color: t.colorScheme.onSurfaceVariant,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ],
                    // What comes next stands above the steps once they are
                    // all done: under eight ticked rows it was below the
                    // fold, and Done was pressed without it being seen.
                    if (_installed(op)) ...[
                      const UpdateAlertsCard(),
                      // Next, and in this screen: no second card on the way back.
                      const CompanionUpdateNotice(),
                      const CommunityNudge(),
                    ],
                    const SizedBox(height: 20),
                    Card(
                      child: Column(
                        children: [
                          for (final (i, s) in op.steps.indexed) ...[
                            if (i > 0) const Divider(indent: 56),
                            _StepRow(s),
                          ],
                        ],
                      ),
                    ),
                    if (!running &&
                        !op.failed &&
                        !op.cancelled &&
                        op.doneNote != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        op.doneNote!,
                        key: const ValueKey('done-note'),
                        style: t.textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (!running && op.cancelled && op.cancelNote != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        op.cancelNote!,
                        key: const ValueKey('cancel-note'),
                        style: t.textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (op.offersReconnect) ...[
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        key: const ValueKey('reconnect-after-send'),
                        icon: const Icon(Icons.cable_rounded),
                        label: const Text('Reconnect'),
                        onPressed: ref.watch(
                              connectionProvider.select((c) => c.busy),
                            )
                            ? null
                            : () {
                                final conn = ref.read(
                                  connectionProvider.notifier,
                                );
                                ref.read(operationProvider.notifier).clear();
                                Navigator.of(context).pop();
                                conn.reconnect();
                              },
                      ),
                    ],
                    // Nothing more specific to offer: say how to go on.
                    if (!running &&
                        op.failed &&
                        !op.offersReconnect &&
                        !op.offersReplace &&
                        op.manual == null) ...[
                      const SizedBox(height: 16),
                      Text(
                        op.onScooter
                            ? 'Check that the scooter is switched on and the phone is still on its network, then try again. '
                                'If it keeps failing, Share logs on the scooter screen lets you send a report.'
                            : 'Check the phone\'s internet connection, then try again.',
                        key: const ValueKey('failed-hint'),
                        style: t.textTheme.bodyMedium?.copyWith(
                          color: t.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (running && op.onScooter) ...[
                      const SizedBox(height: 16),
                      Text(
                        'Keep the phone and the scooter on the same network until this finishes.',
                        style: t.textTheme.bodySmall?.copyWith(
                          color: t.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    // Android refused it for the key of the OpenDash there:
                    // removing that one is the way on, not a download by hand.
                    if (op.offersReplace) ...[
                      const SizedBox(height: 16),
                      Text(
                        "Replace removes the OpenDash that's on the scooter, with its settings, and installs this one.",
                        style: t.textTheme.bodyMedium?.copyWith(
                          color: t.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        key: const ValueKey('replace-opendash'),
                        style: FilledButton.styleFrom(
                          backgroundColor: t.colorScheme.error,
                          foregroundColor: t.colorScheme.onError,
                        ),
                        icon: const Icon(Icons.swap_horiz_rounded),
                        label: const Text('Replace'),
                        onPressed: ref.watch(actionsEnabledProvider)
                            ? () => replaceAfterFailure(context, ref)
                            : null,
                      ),
                    ],
                    if (!running &&
                        op.failed &&
                        op.manual != null &&
                        !op.offersReplace) ...[
                      const SizedBox(height: 16),
                      Text(
                        op.manual!.hint,
                        style: t.textTheme.bodyMedium?.copyWith(
                          color: t.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.open_in_new_rounded),
                        label: Text(byHandLabel(op.manual!.url)),
                        onPressed: () => openUrl(context, ref, op.manual!.url),
                      ),
                      if (op.manual!.canPickApk) ...[
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          icon: const Icon(Icons.folder_open_rounded),
                          label: const Text('Choose APK'),
                          onPressed: ref.watch(actionsEnabledProvider)
                              ? () {
                                  ref.read(operationProvider.notifier).clear();
                                  Navigator.of(context).pop(true);
                                }
                              : null,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: running
                    ? OutlinedButton.icon(
                        onPressed: () =>
                            ref.read(operationProvider.notifier).cancel(),
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: const Text('Cancel'),
                      )
                    : canPreviewTrial
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                              onPressed: () {
                                ref.read(operationProvider.notifier).clear();
                                Navigator.of(context).pop();
                              },
                              child: const Text('Done'),
                            ),
                          ),
                          TextButton(
                            key: const ValueKey('view-live-trial'),
                            onPressed: () {
                              ref.read(operationProvider.notifier).clear();
                              Navigator.of(context).pushReplacement(
                                MaterialPageRoute<void>(
                                  builder: (_) => const ScooterPreviewScreen(),
                                ),
                              );
                            },
                            child: const Text('See the scooter screen'),
                          ),
                        ],
                      )
                    // After a failure the way on is above (Reconnect,
                    // Choose APK, Replace): Done steps back.
                    : op.failed
                    ? OutlinedButton(
                        onPressed: () {
                          ref.read(operationProvider.notifier).clear();
                          Navigator.of(context).pop();
                        },
                        child: const Text('Done'),
                      )
                    : FilledButton(
                        onPressed: () {
                          // OpenDash is in: its phone apps may be offered next.
                          final offer = installsOpenDash(op.remindsOfUpdates, op.steps) && _installed(op) ? projectionOfferFor(ref) : null;
                          ref.read(operationProvider.notifier).clear();
                          if (offer == null) {
                            Navigator.of(context).pop();
                          } else {
                            Navigator.of(context).pushReplacement(
                              MaterialPageRoute<void>(builder: (_) => ProjectionSetupScreen(offer: offer)),
                            );
                          }
                        },
                        child: const Text('Done'),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

bool _installed(OperationState op) =>
    op.remindsOfUpdates &&
    !op.running &&
    !op.failed &&
    !op.cancelled &&
    !op.background;

/// Back while it runs: asked, so a slip of the thumb does not stop an install.
Future<bool> _confirmStop(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Stop?'),
        content: Text(
          '$title is still running. Stop it here? What is done so far stays done.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep going'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Stop'),
          ),
        ],
      ),
    ) ??
    false;

class _Headline extends StatelessWidget {
  const _Headline({
    required this.running,
    required this.failed,
    required this.warned,
    required this.cancelled,
    this.onScooter = true,
  });
  final bool running, failed, warned, cancelled, onScooter;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final (icon, color, text) = running
        ? (
            Icons.sync_rounded,
            t.colorScheme.primary,
            onScooter ? 'Working on your scooter' : 'Getting the update ready',
          )
        : cancelled
        ? (
            Icons.stop_circle_outlined,
            t.colorScheme.onSurfaceVariant,
            'Stopped',
          )
        : failed
        ? (
            Icons.error_outline_rounded,
            t.colorScheme.error,
            "That didn't finish",
          )
        : warned
        ? (
            Icons.check_circle_outline_rounded,
            t.colorScheme.tertiary,
            'Done, with a note',
          )
        : (Icons.check_circle_rounded, t.colorScheme.primary, 'All done');
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            shape: BoxShape.circle,
          ),
          child: running
              ? Padding(
                  padding: const EdgeInsets.all(13),
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: color,
                  ),
                )
              : Icon(icon, color: color),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            text,
            style: t.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow(this.step);
  final OpStep step;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final Widget lead = switch (step.state) {
      StepState.waiting => Icon(
        Icons.radio_button_unchecked_rounded,
        color: cs.outline,
      ),
      StepState.running => SizedBox.square(
        dimension: 22,
        child: CircularProgressIndicator(strokeWidth: 2.5, color: cs.primary),
      ),
      StepState.done => Icon(Icons.check_circle_rounded, color: cs.primary),
      StepState.warning => Icon(
        Icons.warning_amber_rounded,
        color: cs.tertiary,
      ),
      StepState.failed => Icon(Icons.cancel_rounded, color: cs.error),
      StepState.cancelled => Icon(
        Icons.remove_circle_outline_rounded,
        color: cs.onSurfaceVariant,
      ),
    };
    final detailColor = switch (step.state) {
      StepState.failed => cs.error,
      StepState.running => cs.onSurfaceVariant,
      _ => cs.tertiary,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 24, child: Center(child: lead)),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  step.label,
                  style: t.textTheme.bodyLarge?.copyWith(
                    fontWeight: step.state == StepState.running
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: step.state == StepState.waiting
                        ? cs.onSurfaceVariant
                        : cs.onSurface,
                  ),
                ),
                if (step.progress != null) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: step.progress,
                      minHeight: 6,
                      backgroundColor: cs.surfaceContainerHigh,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${(step.progress! * 100).round()}%',
                    style: t.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                if (step.detail != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    step.detail!,
                    style: t.textTheme.bodyMedium?.copyWith(color: detailColor),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
