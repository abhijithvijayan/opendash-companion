import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';

/// The one title bar of the Scooter, Apps and Themes tabs: the tab's name,
/// the scooter's connection beside it, and the tab's actions on the right.
/// The connection is said once, here, instead of in a card on each tab.
class TabHeader extends StatelessWidget implements PreferredSizeWidget {
  const TabHeader({super.key, required this.title, this.chip, this.actions = const []});

  final String title;
  final Widget? chip;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
        title: chip == null
            ? Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)
            : LayoutBuilder(builder: (context, box) {
                // The chip shortens first, the name only when the chip has
                // nothing left to give: small phones and large text.
                final painter = TextPainter(
                  text: TextSpan(text: title, style: DefaultTextStyle.of(context).style),
                  textScaler: MediaQuery.textScalerOf(context),
                  textDirection: Directionality.of(context),
                  maxLines: 1,
                )..layout();
                final width = painter.width.ceilToDouble();
                painter.dispose();
                const gap = 10.0, chipMin = 52.0;
                final titleWidth = width.clamp(0.0, (box.maxWidth - gap - chipMin).clamp(box.maxWidth / 2, box.maxWidth));
                return Row(children: [
                  SizedBox(width: titleWidth, child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: gap),
                  Flexible(child: Align(alignment: Alignment.centerLeft, child: chip!)),
                ]);
              }),
        actions: actions,
      );
}

/// Connected, connecting or not connected. With [onConnect] and
/// [onOpenScooter] it is a button: connect when not connected, otherwise
/// the Scooter tab, where the connection is managed.
class ConnectionChip extends ConsumerWidget {
  const ConnectionChip({super.key, this.onConnect, this.onOpenScooter});

  final VoidCallback? onConnect;
  final VoidCallback? onOpenScooter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final conn = ref.watch(connectionProvider);
    final connecting = conn.busy && conn.status == null;
    final (label, onTap, tooltip) = conn.connected
        ? ('Connected', onOpenScooter, 'Manage the scooter')
        : connecting
            ? ('Connecting…', onOpenScooter, 'Open the Scooter tab')
            : ('Not connected', onConnect, 'Connect to your scooter');
    final avatar = connecting
        ? SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary))
        : Icon(Icons.circle, size: 10, color: conn.connected ? cs.primary : cs.outline);
    final text = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (onTap == null) {
      return Chip(
        key: const ValueKey('connection-chip'),
        avatar: avatar,
        label: text,
        visualDensity: VisualDensity.compact,
      );
    }
    return Tooltip(
      message: tooltip,
      child: ActionChip(
        key: const ValueKey('connection-chip'),
        avatar: avatar,
        label: text,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onPressed: onTap,
      ),
    );
  }
}
