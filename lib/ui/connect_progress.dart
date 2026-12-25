import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';

/// A step that takes longer says so, and offers Cancel.
const kSlowStep = Duration(seconds: 8);

/// What connecting is doing: each step by name, ticked as it is done. No
/// percentage, as nothing says how long a step will take; the apps are
/// counted.
class ConnectSteps extends ConsumerStatefulWidget {
  const ConnectSteps({super.key});

  @override
  ConsumerState<ConnectSteps> createState() => _ConnectStepsState();
}

class _ConnectStepsState extends ConsumerState<ConnectSteps> {
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _wait() {
    _timer?.cancel();
    _timer = Timer(kSlowStep, () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(connectProgressProvider, (prev, next) {
      // A count that moves is not a step that hangs.
      if (prev?.step == next?.step && prev?.done == next?.done) return;
      setState(() => _slow = false);
      _wait();
    });
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final conn = ref.watch(connectionProvider);
    final now = ref.watch(connectProgressProvider);
    final muted = t.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant);
    final steps = [
      for (final s in ConnectStep.values)
        if (s != ConnectStep.access || (now?.setUp ?? false)) s,
    ];
    Widget row(Widget icon, String text, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        SizedBox.square(dimension: 18, child: icon),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: style ?? t.textTheme.bodyMedium)),
      ]),
    );
    Widget spinner() => CircularProgressIndicator(strokeWidth: 2.5, color: cs.primary);
    String label(ConnectStep s) => switch (s) {
      ConnectStep.finding || ConnectStep.access when s == now?.step => conn.note ?? s.label,
      ConnectStep.apps when now?.step == s && now!.total > 0 => '${s.label}, ${now.done} of ${now.total}',
      _ => s.label,
    };
    return Column(
      key: const ValueKey('connect-steps'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (now == null)
          row(spinner(), conn.note ?? 'Reading the scooter…')
        else
          for (final s in steps)
            if (s.index < now.step.index)
              row(Icon(Icons.check_rounded, size: 18, color: cs.primary), label(s), style: muted)
            else if (s == now.step)
              row(spinner(), label(s))
            else
              row(Icon(Icons.circle_outlined, size: 12, color: cs.outline), label(s), style: muted),
        if (_slow) ...[
          const SizedBox(height: 8),
          Text('Still working. The scooter is slow to answer.', key: const ValueKey('connect-slow'), style: muted),
          TextButton.icon(
            key: const ValueKey('connect-cancel'),
            style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => ref.read(connectionProvider.notifier).disconnect(),
            icon: const Icon(Icons.close_rounded, size: 18),
            label: const Text('Cancel'),
          ),
        ],
      ],
    );
  }
}
