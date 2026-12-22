import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide StepState;

import '../scooter/operations.dart';
import '../state/auto_send.dart';

import '../releases/release.dart';
import '../state/providers.dart';
import 'actions.dart';
import 'release_notes_sheet.dart';
import 'widgets.dart';

/// An OpenDash release newer than [installedBuild], and what to do with it.
/// With [onUpdate] null the notice only tells (not connected yet).
///
/// Connected, it is the one place for the update: Install now ([onUpdate]),
/// or Send to scooter ([onSend], null when the scooter can't take a send),
/// to install from the dashboard later. When OpenDash wants updates sent by
/// itself ([autoOn]), the send counts down first ([autoSendProvider]) and the
/// card says where that is turned off. A send under way shows here too, and
/// [staged] says it is on the scooter already.
class OpenDashUpdateNotice extends ConsumerStatefulWidget {
  const OpenDashUpdateNotice({
    super.key,
    required this.installedBuild,
    this.onUpdate,
    this.onSend,
    this.staged = false,
    this.autoOn = false,
  });
  final int installedBuild;
  final void Function(Release r)? onUpdate;
  final void Function(Release r)? onSend;
  final bool staged;
  final bool autoOn;

  @override
  ConsumerState<OpenDashUpdateNotice> createState() => _OpenDashUpdateNoticeState();
}

class _OpenDashUpdateNoticeState extends ConsumerState<OpenDashUpdateNotice> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final check = ref.watch(openDashReleaseProvider).value;
    final skipped = ref.watch(skippedOpenDashProvider);
    if (check is! ReleaseFound) return const SizedBox.shrink();
    final r = check.release;
    if (!widget.staged && !offerUpdate(r, installedBuild: widget.installedBuild, skippedBuild: skipped)) {
      return r.build == skipped && r.build > widget.installedBuild
          ? SkippedLine(
              key: const ValueKey('opendash-skipped'),
              text: 'You skipped OpenDash ${r.version}.',
              onUndo: () => ref.read(skippedOpenDashProvider.notifier).skip(0),
            )
          : const SizedBox.shrink();
    }
    final connected = widget.onUpdate != null;
    final op = ref.watch(operationProvider);
    final sending = connected && op != null && op.background && op.running;
    final pending = connected ? ref.watch(autoSendProvider) : null;
    final counting = pending != null && pending.release.build == r.build && !sending;
    // Put off with Later: not while this phone is about to send it or has.
    if (!widget.staged && !sending && !counting && updatePutOff(ref.watch(laterOpenDashProvider), r.build, DateTime.now())) {
      return const SizedBox.shrink();
    }
    // A second's tick while counting down, nothing otherwise.
    if (counting && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    } else if (!counting && _tick != null) {
      _tick!.cancel();
      _tick = null;
    }
    final left = counting ? pending.at.difference(DateTime.now()).inSeconds.clamp(0, 999) + 1 : 0;
    final muted = t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final step = sending ? op.steps.where((s) => s.state == StepState.running).firstOrNull : null;
    final released = r.published.isEmpty ? '' : ' Released ${r.published}.';
    final small = FilledButton.styleFrom(minimumSize: const Size(0, 40));

    final String body;
    if (!connected) {
      body = 'Connect to your scooter to update.$released';
    } else if (sending) {
      body = "Sending it to the scooter. Then you can install it from the dashboard's Settings, Updates, whenever it suits you.";
    } else if (widget.staged) {
      body = "It's on the scooter: install it from the dashboard's Settings, Updates, or now from here.";
    } else if (counting) {
      body = 'Sending it to the scooter in $left s, to install from the dashboard when it suits you. Or install it now, with the scooter parked.';
    } else {
      body = widget.onSend == null
          ? 'Install it now, with the scooter parked. The dashboard restarts.$released'
          : 'Install it now, with the scooter parked, or send it to the scooter and install it from the dashboard later.$released';
    }

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Notice(
        key: const ValueKey('opendash-update'),
        icon: sending ? Icons.send_to_mobile_outlined : Icons.system_update_rounded,
        title: widget.staged ? 'OpenDash ${r.version} is waiting on the dashboard' : 'OpenDash ${r.version} is out',
        body: body,
        extra: sending || (connected && widget.autoOn && !widget.staged)
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (sending) ...[
                  LinearProgressIndicator(value: step?.progress, minHeight: 6, borderRadius: BorderRadius.circular(4)),
                  if (step != null) ...[
                    const SizedBox(height: 4),
                    Text(step.progress == null ? step.label : '${step.label} · ${(step.progress! * 100).round()}%', style: muted),
                  ],
                ] else
                  Text(
                    "OpenDash's automatic updates are on, so this phone sends new versions to the scooter when it connects. "
                    'Turn them off on the scooter, in Settings, Updates.',
                    style: muted,
                  ),
              ])
            : null,
        // One column: the two things to do, full width, then the quiet
        // choices in a row of their own. A single wrapping row left each
        // button wherever it fell (owner, 2026-12-22).
        actions: [
          UpdateActions(
            buttons: [
              if (connected)
                FilledButton(
                  key: const ValueKey('install-now'),
                  style: small,
                  onPressed: () => widget.onUpdate!(r),
                  child: Text(sending ? 'Install now instead' : 'Install now'),
                ),
              if (connected && !widget.staged && widget.onSend != null && !sending)
                OutlinedButton(
                  key: const ValueKey('send-now'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                  onPressed: () => widget.onSend!(r),
                  child: Text(counting ? 'Send now' : 'Send to scooter'),
                ),
            ],
            links: [
              TextButton(onPressed: () => showReleaseNotes(context, r), child: const Text("What's new")),
              if (counting)
                TextButton(
                  key: const ValueKey('dont-send'),
                  onPressed: () => ref.read(autoSendProvider.notifier).hold(),
                  child: const Text("Don't send"),
                ),
              if (sending)
                TextButton(onPressed: () => ref.read(operationProvider.notifier).cancel(), child: const Text('Stop sending')),
              if (!widget.staged && !sending && !counting)
                TextButton(
                  key: const ValueKey('opendash-later'),
                  onPressed: () => ref.read(laterOpenDashProvider.notifier).later(r.build),
                  child: const Text('Later'),
                ),
              if (!widget.staged && !sending)
                TextButton(onPressed: () => ref.read(skippedOpenDashProvider.notifier).skip(r.build), child: const Text('Skip')),
            ],
          ),
        ],
      ),
    );
  }
}

class CompanionUpdateNotice extends ConsumerWidget {
  const CompanionUpdateNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (kCompanionBuild == 0 || kCompanionCertSha256.isEmpty) return const SizedBox.shrink();
    final check = ref.watch(companionReleaseProvider).value;
    final skipped = ref.watch(skippedCompanionProvider);
    if (check is! ReleaseFound) return const SizedBox.shrink();
    final r = check.release;
    if (!offerUpdate(r, installedBuild: kCompanionBuild, skippedBuild: skipped)) {
      return r.build == skipped && r.build > kCompanionBuild
          ? SkippedLine(
              key: const ValueKey('companion-skipped'),
              text: "You skipped this app's update, ${r.version}.",
              onUndo: () => ref.read(skippedCompanionProvider.notifier).skip(0),
            )
          : const SizedBox.shrink();
    }
    if (updatePutOff(ref.watch(laterCompanionProvider), r.build, DateTime.now())) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Notice(
        icon: Icons.phone_android_rounded,
        title: 'This app has an update: ${r.version}',
        actions: [
          UpdateActions(
            buttons: [
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: () => updateCompanion(context, ref, r),
                child: const Text('Update'),
              ),
            ],
            links: [
              TextButton(onPressed: () => showReleaseNotes(context, r, name: 'OpenDash Companion'), child: const Text("What's new")),
              TextButton(
                key: const ValueKey('companion-later'),
                onPressed: () => ref.read(laterCompanionProvider.notifier).later(r.build),
                child: const Text('Later'),
              ),
              TextButton(onPressed: () => ref.read(skippedCompanionProvider.notifier).skip(r.build), child: const Text('Skip')),
            ],
          ),
        ],
      ),
    );
  }
}

/// What is left of a skipped update's banner: one line and the way back. A
/// skip by mistake had none (owner, 2026-12-22).
class SkippedLine extends StatelessWidget {
  const SkippedLine({super.key, required this.text, required this.onUndo});
  final String text;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [
        Expanded(child: Text(text, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant))),
        TextButton(onPressed: onUndo, child: const Text('Show it again')),
      ]),
    );
  }
}

/// An update banner's actions: [buttons] one under another at full width,
/// then [links] spread along one row (wrapping only at large text).
class UpdateActions extends StatelessWidget {
  const UpdateActions({super.key, required this.buttons, required this.links});
  final List<Widget> buttons;
  final List<Widget> links;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final b in buttons) Padding(padding: const EdgeInsets.only(bottom: 8), child: b),
          Wrap(alignment: WrapAlignment.spaceBetween, children: links),
        ]),
      );
}
