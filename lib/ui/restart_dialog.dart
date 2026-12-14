import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../scooter/memory.dart';
import '../scooter/parse.dart';
import 'widgets.dart' show kParkedWarning;

/// Asks before restarting the scooter, after asking OpenDash whether it is
/// parked ([check]). A scooter that is moving or charging can't be restarted
/// from here. When OpenDash can't tell (not installed, not running, stuck, or
/// without the scooter's data), the rider ticks that it is parked. The dialog
/// closes itself after [seconds], so a tap that opened it by mistake does
/// nothing; nothing ever restarts on a timer.
///
/// Null: not restarting. Otherwise whether the rider vouched for park
/// (false: OpenDash checked).
Future<bool?> showRestartScooterDialog(
  BuildContext context,
  Future<RestartCheck> check, {
  int seconds = 10,
}) => showDialog<bool>(
  context: context,
  builder: (_) => RestartScooterDialog(check: check, seconds: seconds),
);

class RestartScooterDialog extends StatefulWidget {
  const RestartScooterDialog({super.key, required this.check, this.seconds = 10});
  final Future<RestartCheck> check;
  final int seconds;

  @override
  State<RestartScooterDialog> createState() => _RestartScooterDialogState();
}

class _RestartScooterDialogState extends State<RestartScooterDialog> {
  RestartCheck? _check;
  late int _left = widget.seconds;
  bool _parked = false;
  Timer? _countdown;

  @override
  void initState() {
    super.initState();
    widget.check.then((c) {
      if (!mounted) return;
      setState(() => _check = c);
      if (c.blocked) return;
      _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (_left <= 1) {
          _countdown?.cancel();
          Navigator.of(context).pop();
          return;
        }
        setState(() => _left--);
      });
    });
  }

  @override
  void dispose() {
    _countdown?.cancel();
    super.dispose();
  }

  static const _after =
      'The screen goes dark while the scooter restarts. Give it about a minute, then reconnect in this app.';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = _check;
    if (c == null) {
      return AlertDialog(
        title: const Text('Restart the scooter?'),
        content: const Row(children: [
          SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 16),
          Expanded(child: Text('Checking the scooter is parked…')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
      );
    }
    if (c.blocked) {
      return AlertDialog(
        title: const Text("Can't restart now"),
        content: Text('${restartRefusal(c)}\n\nThe scooter can only be restarted while it is parked and not charging.'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      );
    }
    final vouch = !c.cleared;
    final can = !vouch || _parked;
    return AlertDialog(
      title: const Text('Restart the scooter?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(vouch
                ? "OpenDash can't see the scooter right now, so this app can't check that it is parked. Restart only while it is parked and not charging. $_after"
                : 'OpenDash checked: the scooter is parked and not charging. $_after'),
            if (vouch) ...[
              const SizedBox(height: 8),
              CheckboxListTile(
                key: const ValueKey('restart-parked'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _parked,
                onChanged: (v) => setState(() => _parked = v ?? false),
                title: const Text('The scooter is parked and not charging'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          key: const ValueKey('restart-confirm'),
          onPressed: can ? () => Navigator.pop(context, vouch) : null,
          child: Text(
            'Restart ($_left)',
            style: TextStyle(color: can ? t.colorScheme.error : null, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

/// The rider's answer to [LowMemoryRestartDialog]: restart after closing
/// [close], or with nothing closed when it is empty.
class LowMemoryRestart {
  const LowMemoryRestart(this.close);
  final List<MemoryHog> close;
}

/// Restarting OpenDash while the scooter is low on memory: Android may kill
/// it again as it starts, and it comes up blank. [hogs] are the apps that
/// may be closed, most memory first. Null: not restarting.
Future<LowMemoryRestart?> showLowMemoryRestartDialog(
  BuildContext context,
  MemInfo info,
  Future<List<MemoryHog>> hogs,
) => showDialog<LowMemoryRestart>(
  context: context,
  builder: (_) => LowMemoryRestartDialog(info: info, hogs: hogs),
);

/// "The scooter is low on memory (180 MB free). Intra is using 1.1 GB."
String lowMemorySaying(MemInfo info, List<MemoryHog> named) =>
    'The scooter is low on memory (${formatMb(info.availableMb)} free).'
    '${named.isEmpty ? '' : ' ${hogsLine(named)}.'}';

class LowMemoryRestartDialog extends StatelessWidget {
  const LowMemoryRestartDialog({super.key, required this.info, required this.hogs});
  final MemInfo info;
  final Future<List<MemoryHog>> hogs;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<MemoryHog>>(
    future: hogs,
    builder: (context, snap) {
      final cancel = TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'));
      if (snap.connectionState != ConnectionState.done) {
        return AlertDialog(
          title: const Text('Restart OpenDash?'),
          content: const SingleChildScrollView(
            child: Row(children: [
              SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
              SizedBox(width: 16),
              Expanded(child: Text('The scooter is low on memory. Checking what is using it…')),
            ]),
          ),
          actions: [cancel],
        );
      }
      final named = snap.hasError ? const <MemoryHog>[] : hogsToName(snap.data!);
      // The choices scroll with the words: a long app name at a large text
      // size still fits a small phone.
      return AlertDialog(
        title: const Text('Restart OpenDash?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${lowMemorySaying(info, named)} OpenDash may open to a blank screen until memory is freed.'
                '${named.isEmpty ? ' Restarting the scooter frees it.' : ''}\n\n$kParkedWarning',
              ),
              const SizedBox(height: 16),
              if (named.isNotEmpty) ...[
                FilledButton(
                  key: const ValueKey('low-memory-close-restart'),
                  onPressed: () => Navigator.pop(context, LowMemoryRestart(named)),
                  child: Text('${closeHogsLabel(named)} and restart', textAlign: TextAlign.center),
                ),
                const SizedBox(height: 8),
              ],
              OutlinedButton(
                key: const ValueKey('low-memory-restart-anyway'),
                onPressed: () => Navigator.pop(context, const LowMemoryRestart([])),
                child: const Text('Restart anyway'),
              ),
            ],
          ),
        ),
        actions: [cancel],
      );
    },
  );
}
