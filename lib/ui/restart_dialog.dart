import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../scooter/parse.dart';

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
